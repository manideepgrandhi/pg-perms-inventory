# lib/csv.jq - the inventory rows as CSV (run with jq -r). Every field is quoted. A value that Excel would turn into a
# date, a number (leading zeros, 1E5 ...) or a formula (starts with = + - @ or a tab) is written as ="value", which Excel
# keeps as text. The first line is the header: nothing else comes before it.
def xl: tostring
  | if test("^[=+@\\t\\r-]") or test("^[0-9][0-9.,:/-]*$") or test("^[0-9]{4}-[0-9]{2}-[0-9]{2}") or test("^[0-9]+[eE][-+]?[0-9]+$")
    then "=\"" + gsub("\""; "\"\"") + "\"" else . end;
["server", "port", "database", "level", "object_type", "schema", "object", "column", "grantee", "role_can_login", "privilege",
 "grantable", "granted_by", "access_path", "effective", "needs_set_role", "notes", "collected_at"] as $cols
| ($cols | @csv),
  (.rows[] | . as $r | [$cols[] | ($r[.] // "") | xl] | @csv)
