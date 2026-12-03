# lib/txt.jq - the inventory as an aligned plain-text report (run with jq -r; --argjson info is built by the script).
def pad($n): tostring | . as $s | if ($s | length) >= $n then $s else $s + (" " * ($n - ($s | length))) end;
def maxlen(f): (map(f | tostring | length) | max // 0);
def objname: (if .schema != "" and .level != "schema" then .schema + "." else "" end) + .object + (if .column != "" then " (" + .column + ")" else "" end);
def who: .grantee + (if .role_can_login == "" then "" else " (" + (if .role_can_login == "yes" then "login" else "group" end) + ")" end);

def dbstatus: if .checked then (if .n_objects == 0 then "checked, 0 objects" else "checked" end) else "NOT CHECKED" end;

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
