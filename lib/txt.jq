# lib/txt.jq - the inventory as an aligned plain-text report (run with jq -r; --argjson info is built by the script).
def pad($n): tostring | . as $s | if ($s | length) >= $n then $s else $s + (" " * ($n - ($s | length))) end;
def maxlen(f): (map(f | tostring | length) | max // 0);
def objname: (if .schema != "" and .level != "schema" then .schema + "." else "" end) + .object + (if .column != "" then " (" + .column + ")" else "" end);
def who: .grantee + (if .role_can_login == "" then "" else " (" + (if .role_can_login == "yes" then "login" else "group" end) + ")" end);

def dbstatus: if .checked then (if .n_objects == 0 then "checked, 0 objects" else "checked" end) else "NOT CHECKED" end;

# the --members-of view (lib/members.jq makes the members; one row per member, the routes joined)
def mwho: .member + " (" + .member_type + ")";
def mcell: (if .admin then "yes" else "no" end) + (if .admin_note != "" then " (" + .admin_note + ")" else "" end);
def mconn: if .connected_now == "" then "-" else .connected_now end;
def mrisky: if (.risky | length) == 0 then "-" else "[RISK: " + (.risky | join("; ")) + "]" end;
def bwho: .role + " (" + .role_type + ")";
def mstale: if (.stale | length) == 0 then "-" else "[STALE: " + (.stale | join("; ")) + "]" end;

.databases as $dbs
| .rows as $rows
| .summary as $s
| ([ (if ($s.hidden_by_roles // 0) > 0 then "\($s.hidden_by_roles) rows left out by role_include / role_exclude" else empty end),
     (if ($s.hidden_schemas // 0) > 0 then "\($s.hidden_schemas) schemas left out by schema_include / schema_exclude" else empty end),
     (if ($s.empty_databases // 0) > 0 then "\($s.empty_databases) checked database(s) returned 0 objects" else empty end) ] | join("; ")) as $filters
| "PostgreSQL permissions inventory",
  "Server:      \(.meta.label // "\(.meta.host):\(.meta.port)")",
  "PostgreSQL:  \($info.version_short)",
  "Generated:   \(.meta.collected_at) (\($info.generated_utc))",
  "Scope:       \($info.scope_label)",
  (if $info.view_label != "" then "View:        \($info.view_label)" else empty end),
  "Session:     read-only transaction, statement_timeout=\(.meta.statement_timeout)",
  "Roles:       include \($info.role_include); exclude \($info.role_exclude)  (memberships in excluded roles are still listed)",
  "Schemas:     include \($info.schema_include); exclude \($info.schema_exclude)",
  (if $filters != "" then "Left out:    \($filters)" else empty end),
  ( if .members_view != null then
      .members_view as $mv
      | ($mv.members) as $m
      | ($mv.belongs_to // []) as $b
      | "Totals:      \($mv.count) members of \($mv.role) (\($mv.logins) logins, \($mv.groups) groups; \($mv.direct) direct, \($mv.nested) only through other roles); \($mv.risky) risky; \($mv.stale) with stale flags; belongs to \($mv.belongs_count) role\(if $mv.belongs_count == 1 then "" else "s" end) (\($mv.belongs_direct) direct, \($mv.belongs_nested) only through other roles; \($mv.belongs_risky) risky); \(.summary.checked) of \(.summary.databases) databases checked",
        "",
        "Role:        \($mv.role) (\($mv.role_type))",
        ( if ($b | length) == 0 then empty else
            "",
            "Roles \($mv.role) belongs to",
            ([($b | maxlen(bwho)), 4] | max) as $wb
            | ([($b | maxlen(.how)), 13] | max) as $wh
            | "  " + ("ROLE" | pad($wb)) + "  " + ("HOW IT GOT IN" | pad($wh)) + "  INHERITS WITHOUT SET ROLE  SET ROLE  ADMIN OPTION  RISKY, GAINED THROUGH IT",
              ($b[] | "  " + (bwho | pad($wb)) + "  " + (.how | pad($wh)) + "  " + ((if .inherits then "yes" else "no" end) | pad(25)) + "  " + ((if .set then "yes" else "no" end) | pad(8)) + "  " + ((if .admin then "yes" else "no" end) | pad(12)) + "  " + mrisky)
          end ),
        ( "",
            "Members of \($mv.role)",
            ( if $mv.count == 0 then "  (no members)" else
                ([($m | maxlen(mwho)), 6] | max) as $wm
                | ([($m | maxlen(.how)), 13] | max) as $wh
                | ([($m | maxlen(mcell)), 12] | max) as $wa
                | ([($m | maxlen(mrisky)), 5] | max) as $wr
                | "  " + ("MEMBER" | pad($wm)) + "  " + ("HOW IT GOT IN" | pad($wh)) + "  CAN LOG IN  INHERITS WITHOUT SET ROLE  " + ("ADMIN OPTION" | pad($wa)) + "  CONNECTED NOW  " + ("RISKY" | pad($wr)) + "  STALE",
                  ($m[] | "  " + (mwho | pad($wm)) + "  " + (.how | pad($wh)) + "  " + ((if .can_login then "yes" else "no" end) | pad(10)) + "  " + ((if .inherits then "yes" else "no" end) | pad(25)) + "  " + (mcell | pad($wa)) + "  " + (mconn | pad(13)) + "  " + (mrisky | pad($wr)) + "  " + mstale)
              end ) )
    else (
  "Totals:      \(.summary.rows) rows; \(.summary.roles) roles (\(.summary.logins) logins, \(.summary.groups) groups); \(.summary.needs_set_role) need SET ROLE; \(.summary.checked) of \(.summary.databases) databases checked",
  ( if .servers then
      (.servers | maxlen(.label)) as $wl
      | "", "Servers",
        ("  " + ("SERVER" | pad([$wl, 6] | max)) + "  STATUS       VERSION           ROWS  NOTE"),
        (.servers[] | "  " + (.label | pad([$wl, 6] | max)) + "  " + ((if .status == "ok" then "ok" else (.status | ascii_upcase) end) | pad(11)) + "  "
            + (.version | pad(16)) + "  " + (.rows | pad(4)) + "  " + (if .status == "ok" then (if .not_checked > 0 then "\(.not_checked) of \(.databases) databases not checked" else "" end) else .reason end))
    else empty end ),
  "",
  "Databases",
  ( ($dbs | maxlen(.name)) as $wn
    | ($dbs | maxlen(.owner)) as $wo
    | ($dbs | map(dbstatus | length) | max // 0 | [., 11] | max) as $ws
    | ("  " + ("DATABASE" | pad([$wn, 8] | max)) + "  " + ("OWNER" | pad([$wo, 5] | max)) + "  ROLES  " + ("STATUS" | pad($ws)) + "  WHO CAN CONNECT"),
      ($dbs[] | "  " + (.name | pad([$wn, 8] | max)) + "  " + (.owner | pad([$wo, 5] | max)) + "  "
        + (.roles_with_access | pad(5)) + "  " + (dbstatus | pad($ws)) + "  " + .connect_label
        + (if .checked then "" else "  [" + .reason + "]" end)) ),
  "",
  ( ($rows | map(.database) | reduce .[] as $x ([]; if index($x) then . else . + [$x] end)) as $order
    | ($order[] | . as $d
        | ($rows | map(select(.database == $d))) as $g
        | select(($g | length) > 0)
        | ($g | maxlen(.level)) as $wl
        | ($g | maxlen(.object_type)) as $wt
        | ($g | maxlen(objname)) as $wob
        | ($g | map(who | length) | max) as $wg
        | ($g | maxlen(.privilege)) as $wp
        | ($g | maxlen(.access_path)) as $wa
        | ("== \($d)  (\($g | length) rows) ==",
           ($g[] | "  " + (.level | pad($wl)) + "  " + (.object_type | pad($wt)) + "  " + (objname | pad($wob)) + "  " + (who | pad($wg)) + "  "
              + (.privilege | pad($wp)) + "  " + (.access_path | pad($wa))
              + (if .effective == "no" then "  [not effective]" else "" end)
              + (if .needs_set_role == "yes" then "  [needs SET ROLE]" else "" end)
              + (if .grantable == "yes" then "  [grantable]" else "" end)
              + (if .notes == "" then "" else "  -- " + .notes end)),
           "")) )
    ) end )
