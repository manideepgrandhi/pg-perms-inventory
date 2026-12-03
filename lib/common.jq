# lib/common.jq - small helpers shared by the jq programs (loaded with jq -L lib and: include "common";)

# glob pattern (* and ?) -> anchored regular expression; every other character is taken literally
def glob2re: gsub("(?<c>[.+^$(){}|\\[\\]\\\\])"; "\\\(.c)") | gsub("\\*"; ".*") | gsub("\\?"; ".") | "^" + . + "$";
def globmatch($pats; $flags): . as $n | any($pats[]; . as $p | $n | test($p | glob2re; $flags));
def yn: if . then "yes" else "no" end;
# join two notes with "; ", leaving out an empty one
def nj($a; $b): [$a, $b] | map(select(. != null and . != "")) | join("; ");
# join a list of notes with "; ", leaving out empty ones
def njs($a): $a | map(select(. != null and . != "")) | join("; ");
# options and role settings are "key=value" strings: the value of a secret-looking key (mask_patterns, or "password") becomes ********
def maskkv($masks): if type == "string" and test("^[^=]*=") then capture("^(?<k>[^=]*)=(?<v>.*)$"; "s") | if (.k | globmatch($masks; "i")) or ((.k | ascii_downcase) == "password") then "\(.k)=********" else "\(.k)=\(.v)" end else . end;
# one database's facts (lib/dbfacts.sql) with the secret option values of the foreign-data objects masked
def maskdb($masks): reduce ("fdws", "fservers", "user_mappings", "foreign_tables") as $k (.; if .[$k] then .[$k] |= map(if .options then .options |= map(maskkv($masks)) else . end) else . end);
# the server facts (lib/facts.sql) with the secret values of the role settings masked
def maskfacts($masks): if .role_settings then .role_settings |= map(if .settings then .settings |= map(maskkv($masks)) else . end) else . end;
