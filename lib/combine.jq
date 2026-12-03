# lib/combine.jq - one report for several servers. Run with jq -s over the per-server entry files:
#   {label, status: "ok" | "unreachable" | "failed", reason, version, bundle: the server's inventory bundle, or null}
# Named argument: $view (bool). false: rows exactly as in the per-server reports (CSV, which has server and port columns).
# true: the database name gets the server in front ("host:port name"), so the text and HTML reports keep servers apart.
def sum(f): map(f // 0) | add // 0;
. as $e
| ($e | map(select(.bundle != null))) as $ok
| def srv($b): "\($b.meta.host):\($b.meta.port)";
  def fix: if $view then .database = "\(.server):\(.port) \(.database)" else . end;
  ($ok | map(.bundle.summary)) as $s
| {meta: {host: "\($e | length) servers", port: "", label: "\($e | length) servers: \($e | map(.label) | join(", "))",
          collected_at: ($ok[0].bundle.meta.collected_at // ""), version: "", statement_timeout: ($ok[0].bundle.meta.statement_timeout // ""),
          login: ($ok[0].bundle.meta.login // ""), read_only: "on"},
   servers: ($e | map({label: .label, status: .status, reason: .reason, version: (.version // ""), rows: (.bundle.summary.rows // 0),
                       databases: (.bundle.summary.databases // 0), not_checked: (.bundle.summary.not_checked // 0)})),
   databases: [ $ok[] | .bundle as $b | $b.databases[] | . + {server: srv($b)} | if $view then .name = "\(.server) \(.name)" else . end ],
   lookup: null,
   rows: [ $ok[] | .bundle.rows[] | fix ],
   summary: { roles: ($s | sum(.roles)), logins: ($s | sum(.logins)), groups: ($s | sum(.groups)), rows: ($s | sum(.rows)),
              server_rows: ($s | sum(.server_rows)), database_rows: ($s | sum(.database_rows)), schema_rows: ($s | sum(.schema_rows)),
              object_rows: ($s | sum(.object_rows)), default_rows: ($s | sum(.default_rows)), fdw_rows: ($s | sum(.fdw_rows)),
              needs_set_role: ($s | sum(.needs_set_role)), databases: ($s | sum(.databases)), checked: ($s | sum(.checked)),
              not_checked: ($s | sum(.not_checked)), hidden_schemas: ($s | sum(.hidden_schemas)), hidden_by_roles: ($s | sum(.hidden_by_roles)),
                     empty_databases: ($s | sum(.empty_databases)), servers: ($e | length), unreachable: ($e | map(select(.status != "ok")) | length)}}
