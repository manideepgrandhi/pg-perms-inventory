# lib/common.jq - small helpers shared by the jq programs (loaded with jq -L lib and: include "common";)

# glob pattern (* and ?) -> anchored regular expression; every other character is taken literally
def glob2re: gsub("(?<c>[.+^$(){}|\\[\\]\\\\])"; "\\\(.c)") | gsub("\\*"; ".*") | gsub("\\?"; ".") | "^" + . + "$";
def globmatch($pats; $flags): . as $n | any($pats[]; . as $p | $n | test($p | glob2re; $flags));
def yn: if . then "yes" else "no" end;
# join two notes with "; ", leaving out an empty one
def nj($a; $b): [$a, $b] | map(select(. != null and . != "")) | join("; ");
# join a list of notes with "; ", leaving out empty ones
def njs($a): $a | map(select(. != null and . != "")) | join("; ");
