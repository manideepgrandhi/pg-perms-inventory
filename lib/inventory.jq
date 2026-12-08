# lib/inventory.jq - turns the facts JSON (lib/facts.sql) into the inventory rows.
#
# Input:  the facts JSON.
# Named arguments (all come from the settings file or the run, none are built in):
#   $inc $exc $full $masks   arrays of patterns / role names (role_include, role_exclude, full_access_roles, mask_patterns)
#   $scope                   database names to report, in report order
#   $status                  object: database name -> {checked: bool, reason: text}
#   $owners_once             bool (owners_once)
#   $host $port $collected   what the rows say about the server and the run
#   $dbf                     the per-database facts (lib/dbfacts.sql) of the checked databases: [{database name: facts}]
#   $collapse $names_max     collapse_same_schema (bool), collapse_names_max (how many names a collapsed row lists)
#   $role                    "" or a role name: keep only the rows of that role (its own and inherited ones)
#   $with_public             with $role: keep the PUBLIC rows too (what every role gets)
#   $risky                   attributes to flag on members besides SUPERUSER and full_access_roles (lower case: createrole ...; risky_attributes)
#   $members_of              "" or a role name: the --members-of view (no inventory rows, the members of that role instead)
#   $target                     null, or {db, schema, name}: reverse lookup of one schema (name null) or one object
# Output: {meta, databases, rows, summary}. One row is one privilege (or one comma-joined set of them) for one role on one
# object through one access path (direct, via a group chain, PUBLIC).
include "common";
include "members";

. as $f
| (if $target != null then true else $owners_once end) as $oo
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
    | (if $e.grantable == null then "" else ($e.grantable | yn) end) as $g
    | if $e.grantee == "PUBLIC" then
        row($db; $level; $ot; $schema; $obj; "PUBLIC"; $priv; $g; $e.grantor; "PUBLIC"; "yes"; "no"; $notes)
      else
        ( if visible($e.grantee) then row($db; $level; $ot; $schema; $obj; $e.grantee; $priv; $g; $e.grantor; "direct"; "yes"; "no"; $notes) else empty end ),
        ( $visn[] as $m | $P[$m][] | select(.target == $e.grantee) | . as $p
          | row($db; $level; $ot; $schema; $obj; $m; $priv; $g; $e.grantor; ($p.chain | join(" → "));
                ($p.effective | yn); ((($p.effective | not) and $p.set) | yn); nj($notes; via_note($p; $m))) )
      end;
  # every role that reaches $own through memberships holds the owner's full access (shown once instead of on every object)
  def owner_member_rows($db; $level; $ot; $schema; $obj; $own; $what; $nc):
    $visn[] as $m | $P[$m][] | select(.target == $own) | . as $p
    | row($db; $level; $ot; $schema; $obj; $m; "ALL"; ""; ""; ($p.chain | join(" → ")); ($p.effective | yn); ((($p.effective | not) and $p.set) | yn);
          nj($nc; nj("full access as a member of \($own), the \($what)"; (if $p.effective then "" else via_note($p; $m) end))));
  def privrank: {"CONNECT": 0, "CREATE": 1, "TEMP": 2, "USAGE": 3, "SELECT": 4, "INSERT": 5, "UPDATE": 6, "DELETE": 7,
                 "TRUNCATE": 8, "REFERENCES": 9, "TRIGGER": 10, "EXECUTE": 11, "SET": 12, "ALTER SYSTEM": 13, "MAINTAIN": 14,
                 "OWNER": 15, "ALL": 16, "MEMBER": 17, "USER MAPPING": 18, "ATTRIBUTES": 19, "NONE": 20};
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
                "tablespace owner" + (if $oo then "; implicit full access" else "" end))
          else empty end ),
        ( $t.acl[] | select(($oo | not) or .grantee != $t.owner) | grant_rows("(server)"; "server"; "tablespace"; ""; $t.name; "") ) ),
    ( $f.parameters[] | . as $p
      | $p.acl[] | select(($oo | not) or ((($R[.grantee].super) // false) | not))
      | grant_rows("(server)"; "server"; "parameter"; ""; $p.name; "") );

# ------------------------------------------------------------------ database level
  def full_row($db; $grantee; $grantable; $path; $eff; $needs; $notes):
    row($db; "database"; "database"; ""; $db; $grantee; "ALL"; $grantable; ""; $path; $eff; $needs; $notes);
  def db_rows($d; $nc):
    ( if visible($d.owner) then
        row($d.name; "database"; "database"; ""; $d.name; $d.owner; "OWNER"; ""; ""; "direct"; "yes"; "no";
            nj($nc; "database owner" + (if $oo then "; implicit full access on this database" else "" end)))
      else empty end ),
    ( $d.acl[] | select(($oo | not) or .grantee != $d.owner) | grant_rows($d.name; "database"; "database"; ""; $d.name; $nc) ),
    ( if $oo then
        ( $vis[] | select(.super)
          | full_row($d.name; .name; "yes"; "direct"; "yes"; "no"; nj($nc; "superuser: implicit full access; not repeated on schemas or objects")) ),
        ( $visn[] as $m | $P[$m][] | select(.target as $t | ($full | index($t)) != null) | . as $p
          | full_row($d.name; $m; "yes"; ($p.chain | join(" → ")); ($p.effective | yn); ((($p.effective | not) and $p.set) | yn);
                     nj($nc; nj("full access as a member of \($p.target) (full_access_roles)"; (if $p.effective then "" else via_note($p; $m) end)))) ),
        ( $visn[] as $m | $P[$m][] | select(.target == $d.owner) | . as $p
          | full_row($d.name; $m; ""; ($p.chain | join(" → ")); ($p.effective | yn); ((($p.effective | not) and $p.set) | yn);
                     nj($nc; nj("full access as a member of the database owner \($d.owner)"; (if $p.effective then "" else via_note($p; $m) end)))) )
      else empty end );

  # pg_read_all_data / pg_write_all_data: a member holds SELECT (or INSERT / UPDATE / DELETE) on every table, view and sequence
  # and USAGE on every schema of every database, whatever the object privileges say. One row set per database and member.
  def predef_rows($d; $nc):
    {"pg_read_all_data": ["SELECT", "USAGE"], "pg_write_all_data": ["INSERT", "UPDATE", "DELETE", "USAGE"]} as $pd
    | $visn[] as $m | $P[$m][] | select($pd[.target] != null) | . as $p
    | $pd[$p.target][] as $priv
    | row($d.name; "database"; "predefined_role"; ""; $p.target; $m; $priv; ""; ""; ($p.chain | join(" → ")); ($p.effective | yn); ((($p.effective | not) and $p.set) | yn);
          nj($nc; nj("\($p.target): \(if $p.target == "pg_read_all_data" then "SELECT on all tables, views and sequences" else "INSERT, UPDATE and DELETE on all tables, views and sequences" end) and USAGE on all schemas, whatever the object privileges say (row-level security still applies)";
                     (if $p.effective then "" else via_note($p; $m) end))));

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


# ------------------------------------------------------------------ schema, object, default-privilege and foreign-data levels
  def plural: {"table": "tables", "view": "views", "matview": "materialized views", "sequence": "sequences", "function": "functions",
               "procedure": "procedures", "type": "types", "foreign_table": "foreign tables", "schema": "schemas", "language": "languages"};
  def singular: {"table": "table", "view": "view", "matview": "materialized view", "sequence": "sequence", "function": "function",
                 "procedure": "procedure", "type": "type", "foreign_table": "foreign table", "schema": "schema", "language": "language"};
  def counted($kind): "\(length) \(if length == 1 then singular[$kind] else plural[$kind] end)";
  def optk: capture("^(?<k>[^=]*)=(?<v>.*)$"; "s");
  def is_secret: (.k | globmatch($masks; "i")) or ((.k | ascii_downcase) == "password");
  def opts_text($o): ($o // []) | map(optk | "\(.k)=\(if is_secret then "********" else .v end)") | join(", ");
  def opts_masked($o): any(($o // [])[]; optk | is_secret);
  def opts_note($o): if (($o // []) | length) == 0 then "" else nj("options: " + opts_text($o); (if opts_masked($o) then "secret-looking values masked" else "" end)) end;

  def schema_rows($d; $nc; $x):
    $x.schemas[] | . as $s
    | (if .owner == "pg_database_owner" then $d.owner else .owner end) as $own
    | (if .owner == "pg_database_owner" then "owned by pg_database_owner, which is the database owner" else "" end) as $ownnote
    | ( if visible($own) then
          row($d.name; "schema"; "schema"; $s.name; $s.name; $own; "OWNER"; ""; ""; "direct"; "yes"; "no";
              njs([$nc, "schema owner" + (if $oo then "; implicit USAGE and CREATE on this schema" else "" end), $ownnote]))
        else empty end ),
      ( $s.acl[] | (if .grantee == "pg_database_owner" then .grantee = $d.owner else . end)
        | select(($oo | not) or .grantee != $own)
        | grant_rows($d.name; "schema"; "schema"; $s.name; $s.name; $nc) ),
      ( if $oo and (($full | index($own)) == null) then owner_member_rows($d.name; "schema"; "schema"; $s.name; $s.name; $own; "schema owner"; $nc) else empty end );

  # owners_once: the owner of the objects of a schema is shown once, with the members of the owner role, not on each object
  def owner_summary($d; $nc; $x):
    [$x.relations[], $x.functions[], $x.types[], $x.foreign_tables[]] | group_by([.schema, .owner])[]
    | . as $g | $g[0].schema as $sch | $g[0].owner as $own | length as $n
    | ($g | group_by(.kind) | map(. as $k | ($k | counted($k[0].kind))) | join(", ")) as $what
    | "all objects owned by \($own) (\($n))" as $lbl
    | ( if visible($own) then
          row($d.name; "object"; "owned_objects"; $sch; $lbl; $own; "OWNER"; ""; ""; "direct"; "yes"; "no";
              nj($nc; "owns \($what) in \($sch); implicit full access to them, not repeated on each object"))
        else empty end ),
      ( if ($full | index($own)) == null then owner_member_rows($d.name; "object"; "owned_objects"; $sch; $lbl; $own; "owner of these objects"; $nc) else empty end );

  def policy_note: njs(["policy \(.policy) (\(if .permissive then "permissive" else "restrictive" end))",
                        (if .using then "USING (\(.using))" else "" end), (if .check then "WITH CHECK (\(.check))" else "" end),
                        (if .enabled then "RLS enabled on \(.schema).\(.table)" else "RLS disabled on \(.schema).\(.table): the policy has no effect" end),
                        (if .forced then "forced: the table owner is subject to it too" else "not forced: the table owner bypasses it" end)]);

  def obj_rows($d; $nc; $x):
    ( [$x.relations[], $x.functions[], $x.types[], $x.languages[]][] | . as $o
      | $o.acl[] | select(($oo | not) or .grantee != $o.owner)
      | grant_rows($d.name; "object"; $o.kind; $o.schema; $o.name; $nc) ),
    ( $x.col_privs[] | . as $c | $c.acl[] | select(($oo | not) or .grantee != $c.owner)
      | grant_rows($d.name; "object"; "column"; $c.schema; $c.table; $nc) | .column = $c.column ),
    ( $x.policies[] | . as $p | ($p.roles[] | select(. != null)) as $r
      | {grantee: $r, priv: $p.cmd, grantable: null, grantor: ""}
      | grant_rows($d.name; "object"; "rls_policy"; $p.schema; $p.table; nj($nc; ($p | policy_note))) );

  def default_rows($d; $nc; $x):
    $x.default_acls[] | . as $da
    | ($da.schema // "") as $sch
    | ("future \(plural | .[$da.kind] // $da.kind) \(if $da.schema then "in \($da.schema)" else "in every schema (global default)" end) created by \($da.creator)") as $nt
    | ( $da.acl[] | select(($oo | not) or .grantee != $da.creator) | grant_rows($d.name; "default"; $da.kind; $sch; "(default)"; nj($nc; $nt)) ),
      ( if $da.revokes_public then
          row($d.name; "default"; $da.kind; $sch; "(default)"; "PUBLIC"; "NONE"; ""; $da.creator; "PUBLIC"; "yes"; "no";
              nj($nc; "the built-in default PUBLIC privileges are revoked for " + $nt))
        else empty end );

  def fdw_rows($d; $nc; $x):
    ( $x.fdws[] | . as $w
      | ( if visible($w.owner) then
            row($d.name; "fdw"; "foreign_data_wrapper"; ""; $w.name; $w.owner; "OWNER"; ""; ""; "direct"; "yes"; "no";
                njs([$nc, "wrapper owner" + (if $oo then "; implicit USAGE" else "" end), opts_note($w.options)]))
          else empty end ),
        ( $w.acl[] | select(($oo | not) or .grantee != $w.owner) | grant_rows($d.name; "fdw"; "foreign_data_wrapper"; ""; $w.name; $nc) ),
        ( if $oo and (($full | index($w.owner)) == null) then owner_member_rows($d.name; "fdw"; "foreign_data_wrapper"; ""; $w.name; $w.owner; "foreign data wrapper owner"; $nc) else empty end ) ),
    ( $x.fservers[] | . as $s
      | ("wrapper=\($s.wrapper)" + (if $s.type then "; type=\($s.type)" else "" end) + (if $s.version then "; version=\($s.version)" else "" end)) as $sn
      | ( if visible($s.owner) then
            row($d.name; "fdw"; "foreign_server"; ""; $s.name; $s.owner; "OWNER"; ""; ""; "direct"; "yes"; "no";
                njs([$nc, $sn, "server owner" + (if $oo then "; implicit USAGE" else "" end), opts_note($s.options)]))
          else empty end ),
        ( $s.acl[] | select(($oo | not) or .grantee != $s.owner) | grant_rows($d.name; "fdw"; "foreign_server"; ""; $s.name; nj($nc; $sn)) ),
        ( if $oo and (($full | index($s.owner)) == null) then owner_member_rows($d.name; "fdw"; "foreign_server"; ""; $s.name; $s.owner; "foreign server owner"; $nc) else empty end ) ),
    ( $x.user_mappings[] | . as $u | select($u.local == "PUBLIC" or visible($u.local))
      | (if $u.options_visible then
           (($u.options // []) | map(optk) | map(select(.k == "user")) | .[0].v) as $ru
           | njs(["remote_user=\($ru // "(not set)")",
                  (($u.options // []) | map(select(optk | .k != "user")) | if length == 0 then "" else "options: " + opts_text(.) end),
                  (if opts_masked($u.options) then "password and secret-looking values masked as ********" else "" end)])
         else "remote_user=hidden (needs owner or superuser); options hidden (needs owner or superuser)" end) as $un
      | row($d.name; "fdw"; "user_mapping"; ""; $u.server; $u.local; "USER MAPPING"; ""; $u.server_owner; (if $u.local == "PUBLIC" then "PUBLIC" else "direct" end); "yes"; "no";
            nj($nc; $un)) ),
    ( $x.foreign_tables[] | . as $t
      | (($t.options // []) | map(optk)) as $o
      | ($o | map(select(.k == "schema_name")) | .[0].v // $t.schema) as $rs
      | ($o | map(select(.k == "table_name")) | .[0].v // $t.name) as $rt
      | (($t.options // []) | map(select(optk | .k | IN("schema_name", "table_name") | not))) as $more
      | "foreign table on server \($t.server); remote schema \($rs), table \($rt)" as $tn
      | ( if visible($t.owner) then
            row($d.name; "fdw"; "foreign_table"; $t.schema; $t.name; $t.owner; "OWNER"; ""; ""; "direct"; "yes"; "no"; njs([$nc, $tn, opts_note($more)]))
          else empty end ),
        ( $t.acl[] | select(($oo | not) or .grantee != $t.owner) | grant_rows($d.name; "fdw"; "foreign_table"; $t.schema; $t.name; nj($nc; $tn)) ) );

  def collapsible: .level == "object" and (.object_type | IN("table", "view", "matview", "sequence", "function", "procedure", "type", "language")) and .column == "";
  # collapse_same_schema: a role with the same privileges on EVERY object of one kind in a schema gets one row, with the names in the notes
  def collapse_rows($counts):
    if $collapse then
      . as $all
      | ($all | map(select(collapsible | not))) as $rest
      | ($all | map(select(collapsible))) as $c
      | $rest + ( $c | group_by([.database, .schema, .object_type, .grantee, .privilege, .grantable, .granted_by, .access_path, .effective, .needs_set_role, .notes])
          | map( . as $g | $g[0] as $r
                 | ($counts["\($r.database)\u0001\($r.schema)\u0001\($r.object_type)"] // 0) as $n
                 | if ($g | length) == $n and $n >= 2 then
                     ($g | map(.object) | sort) as $names
                     | [ $r + {object: "all \(plural | .[$r.object_type]) (\($n))",
                               notes: nj($r.notes; "same privileges on all \($n) \(plural | .[$r.object_type])\(if $r.schema == "" then "" else " in " + $r.schema end) ("
                                         + ($names | if length > $names_max then (.[:$names_max] | join(", ")) + ", ... and \(length - $names_max) more" else join(", ") end) + ")")} ]
                   else $g end)
          | add // [])
    else . end;

  [ $f.databases[] | select(.name as $n | $order[$n] != null) ] as $dbs
| ($dbf[0] // {}) as $dbfacts
# a database without a recorded check result is NOT checked: never assume it was
| {checked: false, reason: "no check result was recorded for this database (internal error)"} as $nostatus
# what the facts of a checked database hold: shown in the database list ("checked, 0 objects") and in the summary
| def facts_counts($d):
    $dbfacts[$d.name] as $x
    | if $x == null then {}
      else {n_schemas: ($x.schemas | length), n_tables: ($x.relations | length), n_objects: (($x.relations | length) + ($x.functions | length) + ($x.types | length)),
            n_defaults: ($x.default_acls | length), n_fdw: (($x.fdws | length) + ($x.fservers | length) + ($x.foreign_tables | length)),
            n_hidden_schemas: (($x.hidden_schemas // []) | length)} end;
  ($dbs | map(. as $d | ($status[$d.name] // $nostatus) as $st | db_entry($d; $st) + facts_counts($d))) as $dblist
| ([ $dbs[] | select($dbfacts[.name] != null) | . as $d | $dbfacts[$d.name] as $x
      | [$x.relations[], $x.functions[], $x.types[], $x.languages[]] | group_by([.schema, .kind])[]
      | {key: "\($d.name)\u0001\(.[0].schema)\u0001\(.[0].kind)", value: length}] | from_entries) as $counts
| ( [server_rows]
    + [ $dbs[] | . as $d | ($status[$d.name] // $nostatus) as $st
        | (if $st.checked then "" else "NOT CHECKED: \($st.reason)" end) as $nc
        | db_rows($d; $nc) ]
    + [ $dbs[] | select($dbfacts[.name] != null) | . as $d | $dbfacts[$d.name] as $x
        | predef_rows($d; ""),
          schema_rows($d; ""; $x), (if $oo then owner_summary($d; ""; $x) else empty end),
          obj_rows($d; ""; $x), default_rows($d; ""; $x), fdw_rows($d; ""; $x) ] ) as $raw
| ( if $target == null then {sel: $raw, lookup: null}
    else
      $target as $t
      | def omatch: (.object == $t.name) or ((.object | sub("\\(.*$"; "")) == $t.name);
      ( [ $dbs[] | select($dbfacts[.name] != null and ($t.db == null or .name == $t.db)) | . as $d | $dbfacts[$d.name] as $x
          | select(any($x.schemas[]; .name == $t.schema))
          | {d: $d,
             objs: (if $t.name == null then []
                    else [$x.relations[], $x.functions[], $x.types[], $x.foreign_tables[]]
                         | map(select(.schema == $t.schema and ((.name == $t.name) or ((.name | sub("\\(.*$"; "")) == $t.name)))) end)} ] ) as $hits0
      | (if $t.name == null then $hits0 else ($hits0 | map(select(.objs | length > 0))) end) as $hits
      | ($hits | map(.d.name)) as $hdb
      | { sel: ( [ $raw[] | select(((.database as $db | $hdb | index($db)) != null) and (
                      (.level == "database" and (.object_type == "predefined_role" or (.privilege | IN("CONNECT", "ALL", "OWNER"))))
                      or (.level == "schema" and .schema == $t.schema)
                      or ($t.name != null and .level == "object" and .schema == $t.schema and .object_type != "owned_objects" and omatch)
                      or ($t.name != null and .level == "fdw" and .object_type == "foreign_table" and .schema == $t.schema and omatch))) ]
                 + [ $hits[] | . as $h | $h.objs[] | . as $o
                     | (if $o.kind == "foreign_table" then "fdw" else "object" end) as $lv
                     | ( if visible($o.owner) then
                           row($h.d.name; $lv; $o.kind; $o.schema; $o.name; $o.owner; "OWNER"; ""; ""; "direct"; "yes"; "no"; "object owner; implicit full access")
                         else empty end ),
                       ( if ($full | index($o.owner)) == null then
                           owner_member_rows($h.d.name; $lv; $o.kind; $o.schema; $o.name; $o.owner; "owner of this object"; "")
                         else empty end ) ] ),
          lookup: { target: $t,
                    matches: ($hits | map({database: .d.name, objects: (.objs | map({schema, name, kind, owner}))})),
                    error: ( if $t.db != null and (($dbs | map(.name)) | index($t.db)) == null then "database \($t.db) is not part of this run"
                             elif $t.db != null and (($status[$t.db].checked // false) | not) then "database \($t.db) could not be checked (\($status[$t.db].reason // "unknown"))"
                             elif ($hits0 | length) == 0 then "schema \($t.schema) was not found in any checked database"
                             elif ($hits | length) == 0 then "no table, view, sequence, function, type or foreign table named \($t.name) in schema \($t.schema)"
                             else null end) } }
    end ) as $look
| def lvl: {"server": 0, "database": 1, "schema": 2, "object": 3, "default": 4, "fdw": 5}[.level] // 9;
  def otr: {"role_attribute": 0, "role_membership": 1, "role_setting": 2, "tablespace": 3, "parameter": 4, "database": 0, "predefined_role": 1, "schema": 0,
            "owned_objects": 0, "table": 1, "view": 2, "matview": 3, "sequence": 4, "function": 5, "procedure": 6, "type": 7, "language": 8,
            "column": 9, "rls_policy": 10, "foreign_data_wrapper": 0, "foreign_server": 1, "user_mapping": 2, "foreign_table": 3}[.object_type] // 9;
  ($look.sel | group_rows | (if $target == null then collapse_rows($counts) else . end)
   | (if $role != "" then map(select(.grantee == $role or ($with_public and .grantee == "PUBLIC"))) else . end)
   | map(. + {server: $host, port: $port, collected_at: $collected})
   | sort_by([lvl, ($order[.database] // -1), .schema, otr, .object, .column,
              (if .grantee == "PUBLIC" then 1 else 0 end), .grantee, (if .access_path == "direct" then 0 else 1 end), .access_path, .privilege])
   | (if $members_of != "" then [] else . end)) as $rows
| members_all($f; $dbfacts; $inc; $exc; $full; $risky) as $members
| belongs_all($f; $full; $risky) as $belongs
| {meta: {host: $host, port: $port, collected_at: $collected, version: $f.version, version_num: $f.version_num, login: $f.login,
          read_only: $f.read_only, statement_timeout: $f.statement_timeout, has_read_all_settings: $f.has_read_all_settings, sessions_visible: ($f.sessions_visible // false)},
   databases: $dblist,
   lookup: $look.lookup,
   members: $members,
   belongs_to: $belongs,
   members_view: (if $members_of == "" then null
                  else members_summary($members[$members_of] // []; $members_of) + belongs_summary($belongs[$members_of] // [])
                       + {role_type: (if any($f.roles[]; .name == $members_of and .login) then "login" else "group" end)} end),
   rows: $rows,
   summary: {roles: ($vis | length), logins: ($vis | map(select(.login)) | length), groups: ($vis | map(select(.login | not)) | length),
             rows: ($rows | length), server_rows: ($rows | map(select(.level == "server")) | length),
             database_rows: ($rows | map(select(.level == "database")) | length),
             schema_rows: ($rows | map(select(.level == "schema")) | length),
             object_rows: ($rows | map(select(.level == "object")) | length),
             default_rows: ($rows | map(select(.level == "default")) | length),
             fdw_rows: ($rows | map(select(.level == "fdw")) | length),
             needs_set_role: ($rows | map(select(.needs_set_role == "yes")) | length),
             databases: ($dblist | length), checked: ($dblist | map(select(.checked)) | length),
             not_checked: ($dblist | map(select(.checked | not)) | length),
             empty_databases: ($dblist | map(select(.checked and .n_objects == 0)) | length),
             hidden_schemas: ($dblist | map(.n_hidden_schemas // 0) | add // 0), hidden_by_roles: 0}}
