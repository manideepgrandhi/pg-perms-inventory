# lib/html.jq - the inventory as one self-contained HTML page (run with jq -r).
# Named arguments: $info (header facts built by the script), $css and $js (lib/report.css, lib/report.js as text).
def e: tostring | @html;
def pill($v): if $v == "yes" then "<span class=\"pill yes\">yes</span>" else "<span class=\"pill no\">no</span>" end;
def setpill($v): if $v == "yes" then "<span class=\"pill set\">yes</span>" else "<span class=\"pill no\">no</span>" end;
def card($v; $l; $s; $cls): "<div class=\"card \($cls)\"><div class=\"v\">\($v | e)</div><div class=\"l\">\($l | e)</div><div class=\"s\">\($s | e)</div></div>";
def opt($v; $l): "<option value=\"\($v | e)\">\($l | e)</option>";

# the privilege rows go into the page as data (see report.js): a list of the distinct values, then each column as positions in that list.
# Values are JSON-encoded one by one so a "<" can be written as \u003c (no "</script>" can end the script early); gsub runs only where needed.
def js: tojson | if contains("<") then gsub("<"; "\\u003c") else . end;
def rowkeys: ["database", "level", "object_type", "schema", "object", "column", "grantee", "role_can_login", "privilege", "grantable", "granted_by", "access_path", "effective", "needs_set_role", "notes"];
def pagedata($rows; $mem; $bel):
  rowkeys as $K
  | (reduce $rows[] as $r ({}; reduce $K[] as $k (.; .[$r[$k] | tostring] = 1)) | keys) as $d
  | (reduce range(0; $d | length) as $i ({}; .[$d[$i]] = $i)) as $ix
  | ([$rows[] | select(.object_type == "role_attribute") | .object] | unique
     | map(. as $n | select($mem[$n] != null or $bel[$n] != null) | "\($n | js):" + ({m: ($mem[$n] // []), b: ($bel[$n] // [])} | js)) | join(",")) as $panels
  | "{\"d\":[" + ($d | map(js) | join(",")) + "],\"c\":" + ([$K[] as $k | [$rows[] | $ix[.[$k] | tostring]]] | tojson) + ",\"mem\":{" + $panels + "}}";
def mpill($v): if $v == "yes" then "<span class=\"pill yes\">yes</span>" elif $v == "no" then "<span class=\"pill no\">no</span>" elif $v == "unknown" then "<span class=\"pill set\">unknown</span>" else "<span class=\"muted\">-</span>" end;
def mflags: [ (.risky[] | "<span class=\"pill risk\" title=\"Risky: \(. | e)\">\(. | e)</span>"), (.stale[] | "<span class=\"pill stale\" title=\"Stale: \(. | e)\">\(. | e)</span>") ] | if length == 0 then "<span class=\"muted\">-</span>" else join(" ") end;
def mtable($list):
  "<table class=\"members\"><thead><tr><th>Member</th><th>How it got in</th><th>Can log in</th><th>Inherits without SET ROLE</th><th>Admin option</th><th>Connected now</th><th>Flags</th></tr></thead><tbody>"
  + ($list | map("<tr><td>\(.member | e) <span class=\"q\">(\(.member_type))</span></td><td class=\"wrap\">\(.how | e)</td><td>\(mpill(if .can_login then "yes" else "no" end))</td><td>\(mpill(if .inherits then "yes" else "no" end))</td>"
        + "<td>\(mpill(if .admin then "yes" else "no" end))\(if .admin_note != "" then " <span class=\"q\">(\(.admin_note | e))</span>" else "" end)</td><td>\(mpill(.connected_now))</td><td class=\"flags\">\(mflags)</td></tr>") | join(""))
  + "</tbody></table>";
def msummary($l):
  ($l | length) as $n | ($l | map(select(.can_login)) | length) as $lg | ($l | map(select(.direct)) | length) as $d
  | "\($n) members (\($lg) logins, \($n - $lg) groups; \($d) direct, \($n - $d) only through other roles) &middot; \($l | map(select(.risky | length > 0)) | length) risky &middot; \($l | map(select(.stale | length > 0)) | length) with stale flags";

def btable($list):
  "<table class=\"members\"><thead><tr><th>Role</th><th>How it got in</th><th>Inherits without SET ROLE</th><th>SET ROLE</th><th>Admin option</th><th>Risky, gained through it</th></tr></thead><tbody>"
  + ($list | map("<tr><td>\(.role | e) <span class=\"q\">(\(.role_type))</span></td><td class=\"wrap\">\(.how | e)</td><td>\(mpill(if .inherits then "yes" else "no" end))</td><td>\(mpill(if .set then "yes" else "no" end))</td>"
        + "<td>\(mpill(if .admin then "yes" else "no" end))</td><td class=\"flags\">\(.stale = [] | mflags)</td></tr>") | join(""))
  + "</tbody></table>";
def bsummary($l):
  ($l | length) as $n | ($l | map(select(.direct)) | length) as $d
  | "\($n) role\(if $n == 1 then "" else "s" end) (\($d) direct, \($n - $d) only through other roles) &middot; \($l | map(select(.risky | length > 0)) | length) risky";
. as $b
| $b.summary as $s
| ($b.members // {}) as $mem
| $b.members_view as $mv
| $b.rows as $rows
| ($rows | map(select(.grantee != "") | .grantee) | unique) as $roles
| (["server", "database", "schema", "object", "default", "fdw"] as $lorder | ($rows | map(.level) | unique) | sort_by(. as $l | ($lorder | index($l)) // 9)) as $levels
| ($rows | map(.database) | reduce .[] as $x ([]; if index($x) then . else . + [$x] end)) as $dbnames
| (($b.databases | map(select(.checked | not) | .name)) | join(", ")) as $nc_names
| ([ (if ($s.hidden_by_roles // 0) > 0 then "\($s.hidden_by_roles) rows left out by role_include / role_exclude" else empty end),
     (if ($s.hidden_schemas // 0) > 0 then "\($s.hidden_schemas) schemas left out by schema_include / schema_exclude" else empty end),
     (if ($s.empty_databases // 0) > 0 then "\($s.empty_databases) checked database(s) returned 0 objects" else empty end) ] | join("; ")) as $filters
| ($b.databases | map(
    "<tr\(if $mv == null then " class=\"dbpick\" data-pick=\"\(.name | e)\" tabindex=\"0\"" else "" end)><td>\(.name | e)</td><td>\(.owner | e)</td><td class=\"wrap\">\(.connect_label | e)</td><td>"
    + (if .checked then (.roles_with_access | e) else ((.roles_with_access | tostring) + " (from the privileges only)" | e) end)
    + "</td><td>"
    + (if .checked then
         (if .n_objects == 0 then "<span class=\"pill set\">Checked, 0 objects</span><div class=\"s\">\("\(.n_schemas) schemas listed" + (if (.n_hidden_schemas // 0) > 0 then ", \(.n_hidden_schemas) hidden by schema_include / schema_exclude" else "" end) + "; no tables, views, sequences, functions or types" | e)</div>"
          else "<span class=\"pill yes\">Checked</span>" end)
       else "<span class=\"pill set\">Not checked</span><div class=\"s\">\(.reason | e)</div>" end)
    + "</td></tr>") | join("")) as $dbrows
| ($b.belongs_to // {}) as $bel
| (if $mv == null then pagedata($rows; $mem; $bel) else "null" end) as $data
| ("  <div class=\"cards\" style=\"margin-top:14px\">\(
    card($s.databases; "Databases"; "\($s.checked) checked, \($s.not_checked) not checked"; "c-tot")
    + card($s.roles; "Roles"; "\($s.logins) logins, \($s.groups) group roles"; "c-tot")
    + card($s.rows; "Privilege rows"; "grouped by role, object and access path"; "c-tot")
    + card($s.server_rows; "Server"; "attributes, memberships, settings, tablespaces, parameters"; "c-info")
    + card($s.database_rows; "Database"; "owner, CONNECT / CREATE / TEMP, full access"; "c-info")
    + card($s.schema_rows; "Schema"; "owner, USAGE / CREATE, PUBLIC"; "c-info")
    + card($s.object_rows; "Object"; "tables, views, sequences, functions, types, columns, row security"; "c-info")
    + card($s.default_rows; "Default"; "ALTER DEFAULT PRIVILEGES"; "c-info")
    + card($s.fdw_rows; "Foreign data"; "wrappers, servers, user mappings, foreign tables"; "c-info")
    + card($s.needs_set_role; "Need SET ROLE"; "held through a membership, not effective until SET ROLE"; "c-warn")
    + card($s.not_checked; "Not checked"; (if $s.not_checked > 0 then $nc_names else "every database could be checked" end); (if $s.not_checked > 0 then "c-warn" else "c-info" end))
  )</div>
\(if $filters != "" then "  <p class=\"hint\">Left out or empty: \($filters | e). Settings role_include, role_exclude, schema_include and schema_exclude decide this; run with --debug to see the raw data.</p>\n" else "" end)  <p class=\"hint\">Each row is one privilege set for one grantee on one object through one access path (direct, a group chain, or PUBLIC). Privileges held through a membership are marked <strong>Effective = no</strong> and <strong>Needs SET ROLE = yes</strong> when the role does not inherit them. A role with the same privileges on every table (view, sequence, ...) of a schema has one row, \"all tables (N)\", with the names in the notes. Role-setting and foreign-data option values that match mask_patterns, and user-mapping passwords, are masked. A database marked Not checked could not be connected to by the audit login; its owner and CONNECT privileges still come from the server-wide list.</p>

  <div class=\"toolbar\">
    <label for=\"f-role\">Role</label>
    <select id=\"f-role\" aria-label=\"Filter by role\"><option value=\"\">All roles</option>\($roles | map(opt(.; .)) | join(""))</select>
    <label for=\"f-level\">Level</label>
    <select id=\"f-level\" aria-label=\"Filter by level\"><option value=\"\">All levels</option>\($levels | map(opt(.; .)) | join(""))</select>
    <label for=\"f-db\">Database</label>
    <select id=\"f-db\" aria-label=\"Filter by database\"><option value=\"\">All databases</option>\($dbnames | map(opt(.; .)) | join(""))</select>
    <label for=\"f-text\">Text</label>
    <input type=\"search\" id=\"f-text\" placeholder=\"Search privilege, object, path…\" aria-label=\"Filter by text\">
    <span id=\"shown\"></span>
  </div>

  <h2 id=\"inventory\">All privileges <span class=\"count\" id=\"inv-count\">\($rows | length) rows</span></h2>
  <div class=\"twrap\">
    <table>
      <thead><tr><th>Database</th><th>Level</th><th>Object type</th><th>Schema</th><th>Object</th><th>Column</th><th>Grantee</th><th>Login</th><th>Privilege</th><th>Grantable</th><th>Granted by</th><th>Access path</th><th>Effective</th><th>Needs SET ROLE</th><th>Notes</th></tr></thead>
      <tbody id=\"inv-body\"></tbody>
    </table>
  </div>
  <div id=\"inv-more\" class=\"more\" hidden><span id=\"inv-more-text\"></span> <button type=\"button\" id=\"inv-more-btn\" class=\"rolejump\">Show 500 more</button></div>
") as $privs_html
| ( if $mv == null then ""
    else "\(if ($mv.belongs_to // []) | length > 0 then "  <h2 id=\"belongs\">Roles \($mv.role | e) belongs to <span class=\"count\">\(bsummary($mv.belongs_to))</span></h2>
  <p class=\"desc\">Every role \($mv.role | e) (\($mv.role_type)) is a member of, directly or through other roles. <strong>Inherits without SET ROLE</strong>: its privileges come without SET ROLE on some route. <strong>SET ROLE</strong>: SET ROLE works all the way on some route (attributes such as SUPERUSER and CREATEROLE come only that way). <strong>Admin option</strong>: a hop on the route carries ADMIN OPTION. <span class=\"pill risk\">risky</span>: what it gains through that role.</p>
  <div class=\"twrap\">
    " + btable($mv.belongs_to) + "
  </div>
" else "" end)  <h2 id=\"members\">Members of \($mv.role | e) <span class=\"count\">\(msummary($mv.members))</span></h2>
  <p class=\"desc\">Every member of \($mv.role | e), including members of its member roles. <strong>How it got in</strong>: direct, or the roles in between (alice &rarr; dev_team &rarr; app_read is &quot;via dev_team&quot;); <em>no INHERIT</em> / <em>no SET</em> say what that membership does not allow. <strong>Connected now</strong>: a session in pg_stat_activity when the report ran (PostgreSQL keeps no last-login time; <em>unknown</em> = this login cannot see other sessions). Flags: <span class=\"pill risk\">risky</span> SUPERUSER, members of full_access_roles, the risky_attributes such as CREATEROLE, held by the member or through a role it can use; <span class=\"pill stale\">stale</span> password expired, connection limit 0, a NOLOGIN group that has members but no grants in the databases of this run.</p>
  <div class=\"twrap\">
    \(if ($mv.members | length) == 0 then "<p class=\"hint\">No member (that role_include / role_exclude shows).</p>" else mtable($mv.members) end)
  </div>
" end ) as $members_html
| "<!DOCTYPE html>
<html lang=\"en\" data-theme=\"auto\">
<head>
<meta charset=\"utf-8\">
<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">
<title>\("PostgreSQL permissions inventory - \($b.meta.label // "\($b.meta.host):\($b.meta.port)") - \($b.meta.collected_at)" | e)</title>
<style>
\($css)
</style>
</head>
<body>
<header>
  <div>
    <h1>PostgreSQL permissions inventory</h1>
    <p>Generated \($b.meta.collected_at | e) &middot; \($info.generated_utc | e) &middot; \($b.meta.label // "\($b.meta.host):\($b.meta.port)" | e) &middot; \($info.version_short | e) &middot; \($info.scope_label | e)\(if $info.view_label != "" then " &middot; <strong>View: " + ($info.view_label | e) + "</strong>" else "" end) &middot; read-only transaction, statement_timeout=\($b.meta.statement_timeout | e) &middot; role include: \($info.role_include | e) &middot; role exclude: \($info.role_exclude | e) (memberships in excluded roles are still listed) &middot; schema include: \($info.schema_include | e) &middot; schema exclude: \($info.schema_exclude | e)</p>
  </div>
  <div class=\"theme\" role=\"group\" aria-label=\"Theme\">
    <button type=\"button\" data-theme-btn=\"auto\" aria-pressed=\"true\">Auto</button>
    <button type=\"button\" data-theme-btn=\"light\" aria-pressed=\"false\">Light</button>
    <button type=\"button\" data-theme-btn=\"dark\" aria-pressed=\"false\">Dark</button>
  </div>
</header>
<main>
  <h2 id=\"databases\">Databases <span class=\"count\">\($s.databases)</span></h2>
  <p class=\"desc\">\(if $mv != null then "The databases this run read. A NOLOGIN group counts as having grants when it owns something or holds a privilege in one of the databases that were checked." else "Click a database to filter the privilege table (click again to clear).\(if (($mem | length) + ($bel | length)) > 0 then " Click &#9656; on a role in the server rows to see its members and the roles it belongs to (click again to close); a role name anywhere else takes you there." else "" end) Owners, superusers and members of full-access roles are listed once per database or schema, not on every object. PUBLIC grants are always shown." end)</p>
  <div class=\"twrap\">
    <table class=\"dblist\">
      <thead><tr><th>Database</th><th>Owner</th><th>Who can CONNECT</th><th>Roles with access</th><th>Status</th></tr></thead>
      <tbody>\($dbrows)</tbody>
    </table>
  </div>

\(if $b.servers then
"  <h2 id=\"servers\">Servers <span class=\"count\">\($b.servers | length)</span></h2>
  <div class=\"twrap\">
    <table class=\"dblist\">
      <thead><tr><th>Server</th><th>Status</th><th>PostgreSQL</th><th>Rows</th><th>Note</th></tr></thead>
      <tbody>" + ($b.servers | map("<tr><td>\(.label | e)</td><td>" + (if .status == "ok" then "<span class=\"pill yes\">Read</span>" else "<span class=\"pill set\">\(.status | ascii_upcase | e)</span>" end)
        + "</td><td>\(.version | e)</td><td>\(.rows | e)</td><td class=\"wrap\">" + ((if .status == "ok" then (if .not_checked > 0 then "\(.not_checked) of \(.databases) databases not checked" else "" end) else .reason end) | e) + "</td></tr>") | join("")) + "</tbody>
    </table>
  </div>
" else "" end)
\(if $mv == null then $privs_html else $members_html end)</main>
<script>
var PGDATA = \($data);
\($js)
</script>
</body>
</html>"
