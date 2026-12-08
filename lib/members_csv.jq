# lib/members_csv.jq - the --members-of view as CSV (run with jq -r): one row per member, the routes joined.
# Same Excel protection as lib/csv.jq (keep the two xl functions the same): a value Excel would turn into a date, a number or a formula
# is written as ="value". The first line is the header: nothing else comes before it.
def xl: tostring
  | if test("^[=+@\\t\\r-]") or test("^[0-9][0-9.,:/-]*$") or test("^[0-9]{4}-[0-9]{2}-[0-9]{2}") or test("^[0-9]+[eE][-+]?[0-9]+$")
    then "=\"" + gsub("\""; "\"\"") + "\"" else . end;
def yn: if . then "yes" else "no" end;
["server", "port", "role", "member", "member_type", "can_login", "how_it_got_in", "membership_chain", "inherits_without_set_role",
 "admin_option", "connected_now", "risky_flags", "stale_flags", "collected_at"] as $cols
| .meta as $m
| .members_view as $v
| ($cols | @csv),
  ( $v.members[]
    | [ $m.host, $m.port, $v.role, .member, .member_type, (.can_login | yn), .how, (.routes | join("; ")), (.inherits | yn),
        (.admin | yn) + (if .admin_note != "" then " (" + .admin_note + ")" else "" end),
        .connected_now, (.risky | join("; ")), (.stale | join("; ")), $m.collected_at ]
    | map(xl) | @csv )
