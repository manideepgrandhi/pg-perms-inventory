# lib/inventory.jq - turns the facts JSON (lib/facts.sql) into the inventory rows.
#
# Input:  the facts JSON.
# Named arguments (all come from the settings file or the run, none are built in):
#   $inc $exc $full $masks   arrays of patterns / role names (role_include, role_exclude, full_access_roles, mask_patterns)
#   $scope                   database names to report, in report order
#   $status                  object: database name -> {checked: bool, reason: text}
#   $owners_once             bool (owners_once)
#   $host $port $collected   what the rows say about the server and the run
# Output: {meta, databases, rows, summary}. One row is one privilege (or one comma-joined set of them) for one role on one
# object through one access path (direct, via a group chain, PUBLIC).

# glob pattern (* and ?) -> anchored regular expression; every other character is taken literally
def glob2re: gsub("(?<c>[.+^$(){}|\\[\\]\\\\])"; "\\\(.c)") | gsub("\\*"; ".*") | gsub("\\?"; ".") | "^" + . + "$";
def globmatch($pats; $flags): . as $n | any($pats[]; . as $p | $n | test($p | glob2re; $flags));
def yn: if . then "yes" else "no" end;
def nj($a; $b): [$a, $b] | map(select(. != null and . != "")) | join("; ");

. as $f
| ($f.roles | map({(.name): .}) | add // {}) as $R
| ($f.roles | map(select((.name | globmatch($inc; null)) and (((.name | globmatch($exc; null))) | not)))) as $vis
| ($vis | map(.name)) as $visn
| ($vis | map({(.name): true}) | add // {}) as $visset
| ($scope | to_entries | map({(.value): .key}) | add // {}) as $order
| ($f.memberships | group_by(.member) | map({key: .[0].member, value: .}) | from_entries) as $E

# every group a role can reach, with the chain of memberships and whether each hop inherits / allows SET ROLE
| def up($role; $chain; $eff; $so):
    ($E[$role] // [])[] as $e
    | select(($chain | index($e.grp)) == null)
    | ($chain + [$e.grp]) as $c
    | ($eff and $e.inherit) as $ef
    | ($so and $e.set) as $s
    | ({target: $e.grp, chain: $c, effective: $ef, set: $s}, up($e.grp; $c; $ef; $s));
  ($visn | map({key: ., value: [up(.; [.]; true; true)]}) | from_entries) as $P

| def visible($n): ($visset[$n] // false);
  def login($n): if $n == "PUBLIC" or ($R[$n] | not) then "" else ($R[$n].login | yn) end;
  def row($db; $level; $ot; $schema; $obj; $grantee; $priv; $grantable; $by; $path; $eff; $needs; $notes):
    {database: $db, level: $level, object_type: $ot, schema: $schema, object: $obj, column: "", grantee: $grantee,
     role_can_login: login($grantee), privilege: $priv, grantable: $grantable, granted_by: ($by // ""),
     access_path: $path, effective: $eff, needs_set_role: $needs, notes: $notes};
  def via_note($p; $role):
    if $p.effective then "inherited through the membership chain"
    elif $p.set then "held through membership without INHERIT; effective only after SET ROLE " + $p.target
    else "held through membership without INHERIT or SET; not usable" end;
  # one aclexplode() entry -> the row for its grantee (direct, or PUBLIC) and one row per role that reaches the grantee through memberships
  def grant_rows($db; $level; $ot; $schema; $obj; $notes):
    . as $e
    | ($e.priv | if . == "TEMPORARY" then "TEMP" else . end) as $priv
    | ($e.grantable | yn) as $g
    | if $e.grantee == "PUBLIC" then
        row($db; $level; $ot; $schema; $obj; "PUBLIC"; $priv; $g; $e.grantor; "PUBLIC"; "yes"; "no"; $notes)
      else
        ( if visible($e.grantee) then row($db; $level; $ot; $schema; $obj; $e.grantee; $priv; $g; $e.grantor; "direct"; "yes"; "no"; $notes) else empty end ),
        ( $visn[] as $m | $P[$m][] | select(.target == $e.grantee) | . as $p
          | row($db; $level; $ot; $schema; $obj; $m; $priv; $g; $e.grantor; ($p.chain | join(" → "));
                ($p.effective | yn); ((($p.effective | not) and $p.set) | yn); nj($notes; via_note($p; $m))) )
      end;
  def privrank: {"CONNECT": 0, "CREATE": 1, "TEMP": 2, "USAGE": 3, "SELECT": 4, "INSERT": 5, "UPDATE": 6, "DELETE": 7,
                 "TRUNCATE": 8, "REFERENCES": 9, "TRIGGER": 10, "EXECUTE": 11, "SET": 12, "ALTER SYSTEM": 13, "MAINTAIN": 14,
                 "OWNER": 15, "ALL": 16, "MEMBER": 17, "USER MAPPING": 18, "ATTRIBUTES": 19};
  # same role + object + access path (and grantable / granted by) -> one row, privileges comma-joined
  def group_rows:
    group_by([.database, .level, .object_type, .schema, .object, .column, .grantee, .grantable, .granted_by, .access_path, .effective, .needs_set_role])
    | map(.[0] + {privilege: ([.[].privilege] | unique | sort_by(privrank[.] // 99) | join(", ")),
                  notes: ([.[].notes | select(. != "")] | unique | join("; "))});

# ------------------------------------------------------------------ server level
  def attr_notes:
    ["LOGIN=\(.login | yn)", "SUPERUSER=\(.super | yn)", "CREATEROLE=\(.createrole | yn)", "CREATEDB=\(.createdb | yn)",
     "REPLICATION=\(.replication | yn)", "BYPASSRLS=\(.bypassrls | yn)", "INHERIT=\(.inherit | yn)",
     "CONNECTION LIMIT=\(.connlimit)", "VALID UNTIL=\(.valid_until // "null")"]
    + (if .predefined then ["predefined role"] else [] end)
    + (if (.name as $n | $full | index($n)) != null then ["full-access role (full_access_roles)"] else [] end)
    + (if .inherit then [] else ["NOINHERIT: privileges of its groups apply only after SET ROLE"] end)
    | join("; ");
  def server_rows:
    ( $vis[] | row("(server)"; "server"; "role_attribute"; ""; .name; .name; "ATTRIBUTES"; ""; ""; "direct"; "yes"; "no"; attr_notes) ),
    ( $f.memberships[] | select(visible(.member)) | . as $m
      | ($R[$m.grp] // {}) as $g
      | row("(server)"; "server"; "role_membership"; ""; $m.grp; $m.member; "MEMBER"; ($m.admin | yn); $m.grantor; "direct"; "yes"; "no";
            nj("admin_option=\($m.admin | yn); " +
               (if $m.per_grant then "inherit_option=\($m.inherit | yn); set_option=\($m.set | yn)"
                else "inherit_option=\($m.inherit | yn) (from the member's INHERIT attribute); set_option=n/a (PostgreSQL 16 and later)" end);
               nj((if $g.predefined then "predefined role" else "" end);
                  nj((if (($full | index($m.grp)) != null) then "full-access role (full_access_roles)" else "" end);
                     (if visible($m.grp) then "" else "group hidden as a grantee by role_exclude" end))))) ),
    ( $f.role_settings[] | select(visible(.role)) | . as $rs
      | select($rs.database == null or ($order[$rs.database] != null))
      | $rs.settings[] | capture("^(?<k>[^=]*)=(?<v>.*)$"; "s")
      | (.k | globmatch($masks; "i")) as $masked
      | row(($rs.database // "(server)"); (if $rs.database then "database" else "server" end); "role_setting"; ""; .k; $rs.role; "SET"; ""; ""; "direct"; "yes"; "no";
            nj("value=\(if $masked then "********" else .v end)";
               nj("role-level setting"; nj((if $masked then "value masked (name matches mask_patterns)" else "" end);
                                          (if $rs.database then "applies only in database \($rs.database)" else "" end))))) ),
    ( $f.tablespaces[] | . as $t
      | ( if visible($t.owner) and $t.oid >= 16384 then
            row("(server)"; "server"; "tablespace"; ""; $t.name; $t.owner; "OWNER"; ""; ""; "direct"; "yes"; "no";
                "tablespace owner" + (if $owners_once then "; implicit full access" else "" end))
          else empty end ),
        ( $t.acl[] | select(($owners_once | not) or .grantee != $t.owner) | grant_rows("(server)"; "server"; "tablespace"; ""; $t.name; "") ) ),
    ( $f.parameters[] | . as $p
      | $p.acl[] | select(($owners_once | not) or ((($R[.grantee].super) // false) | not))
      | grant_rows("(server)"; "server"; "parameter"; ""; $p.name; "") );

# ------------------------------------------------------------------ database level
  def full_row($db; $grantee; $grantable; $path; $eff; $needs; $notes):
    row($db; "database"; "database"; ""; $db; $grantee; "ALL"; $grantable; ""; $path; $eff; $needs; $notes);
  def db_rows($d; $nc):
    ( if visible($d.owner) then
        row($d.name; "database"; "database"; ""; $d.name; $d.owner; "OWNER"; ""; ""; "direct"; "yes"; "no";
            nj($nc; "database owner" + (if $owners_once then "; implicit full access on this database" else "" end)))
      else empty end ),
    ( $d.acl[] | select(($owners_once | not) or .grantee != $d.owner) | grant_rows($d.name; "database"; "database"; ""; $d.name; $nc) ),
    ( if $owners_once then
        ( $vis[] | select(.super)
          | full_row($d.name; .name; "yes"; "direct"; "yes"; "no"; nj($nc; "superuser: implicit full access; not repeated on schemas or objects")) ),
        ( $visn[] as $m | $P[$m][] | select(.target as $t | ($full | index($t)) != null) | . as $p
          | full_row($d.name; $m; "yes"; ($p.chain | join(" → ")); ($p.effective | yn); ((($p.effective | not) and $p.set) | yn);
                     nj($nc; nj("full access as a member of \($p.target) (full_access_roles)"; (if $p.effective then "" else via_note($p; $m) end)))) ),
        ( $visn[] as $m | $P[$m][] | select(.target == $d.owner) | . as $p
          | full_row($d.name; $m; ""; ($p.chain | join(" → ")); ($p.effective | yn); ((($p.effective | not) and $p.set) | yn);
                     nj($nc; nj("full access as a member of the database owner \($d.owner)"; (if $p.effective then "" else via_note($p; $m) end)))) )
      else empty end );

  # the database list: who can connect and how many login roles effectively can
  def db_entry($d; $st):
    ($d.acl | map(select(.priv == "CONNECT") | .grantee) | unique) as $cg
    | ($cg | index("PUBLIC") != null) as $public
    | ([$vis[] | select(.login) | .name]) as $logins
    | (if $public then $logins
       else
         ([$vis[] | select(.login) | . as $r | select($r.super or $r.name == $d.owner or (($cg | index($r.name)) != null)) | .name]
          + [$vis[] | select(.login) | . as $r
             | select(any($P[$r.name][]; .effective and (.target as $t | (($cg + [$d.owner] + $full) | index($t)) != null))) | .name])
         | unique
       end) as $can
    | {name: $d.name, owner: $d.owner, allowconn: $d.allowconn, checked: $st.checked, reason: $st.reason,
       public_connect: $public,
       connect_label: (if $public then "PUBLIC (all roles)"
                       else (([$cg[] | select(. != "PUBLIC" and visible(.))] + [$d.owner | select(visible(.))] + [$vis[] | select(.super) | .name])
                             | unique | if length > 0 then join(", ") else "(none visible)" end) + " (no PUBLIC)" end),
       roles_with_access: ($can | length)};

  [ $f.databases[] | select(.name as $n | $order[$n] != null) ] as $dbs
| ($dbs | map(. as $d | ($status[$d.name] // {checked: true, reason: ""}) as $st | db_entry($d; $st))) as $dblist
| ( [server_rows]
    + [ $dbs[] | . as $d | ($status[$d.name] // {checked: true, reason: ""}) as $st
        | (if $st.checked then "" else "NOT CHECKED: \($st.reason)" end) as $nc
        | db_rows($d; $nc) ] ) as $raw
| def lvl: {"server": 0, "database": 1}[.level] // 9;
  def otr: {"role_attribute": 0, "role_membership": 1, "role_setting": 2, "tablespace": 3, "parameter": 4, "database": 0}[.object_type] // 9;
  ($raw | group_rows
   | map(. + {server: $host, port: $port, collected_at: $collected})
   | sort_by([lvl, ($order[.database] // -1), otr, .schema, .object, .column,
              (if .grantee == "PUBLIC" then 1 else 0 end), .grantee, (if .access_path == "direct" then 0 else 1 end), .access_path, .privilege])) as $rows
| {meta: {host: $host, port: $port, collected_at: $collected, version: $f.version, version_num: $f.version_num, login: $f.login,
          read_only: $f.read_only, statement_timeout: $f.statement_timeout, has_read_all_settings: $f.has_read_all_settings},
   databases: $dblist,
   rows: $rows,
   summary: {roles: ($vis | length), logins: ($vis | map(select(.login)) | length), groups: ($vis | map(select(.login | not)) | length),
             rows: ($rows | length), server_rows: ($rows | map(select(.level == "server")) | length),
             database_rows: ($rows | map(select(.level == "database")) | length),
             needs_set_role: ($rows | map(select(.needs_set_role == "yes")) | length),
             databases: ($dblist | length), checked: ($dblist | map(select(.checked)) | length),
             not_checked: ($dblist | map(select(.checked | not)) | length)}}
