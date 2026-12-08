# lib/members.jq - who is a member of each role (directly or through other roles), how the membership works,
# and the risky / stale flags. Loaded by inventory.jq (jq -L lib; include "members";).
# Written for jq 1.6 and later: no "label", no "if" without "else", no trim / pick / abs.
include "common";

# the names that hold a privilege of their own somewhere in the databases that were read:
# owner or grantee of any object, creator or grantee of a default privilege, mapped user, role named in a policy
def mb_granted($f; $dbf):
  ( [ ($f.databases[]?, $f.tablespaces[]?) | .owner, (.acl[]? | .grantee) ]
  + [ $f.parameters[]? | .acl[]? | .grantee ]
  + [ ($dbf | to_entries[] | .value)
      | ( (.schemas[]?, .relations[]?, .functions[]?, .types[]?, .languages[]?, .fdws[]?, .fservers[]?, .foreign_tables[]?, .col_privs[]?)
          | .owner, (.acl[]? | .grantee) ),
        ( .default_acls[]? | .creator, (.acl[]? | .grantee) ),
        ( .user_mappings[]? | .local ),
        ( .policies[]? | .roles[]? ) ] )
  | reduce .[] as $n ({}; if $n == null then . else .[$n] = true end);

# every role that is a member of $grp, directly or through other roles: one entry per route
# (member, chain member -> ... -> $grp, whether the route inherits all the way, allows SET ROLE all the way, carries ADMIN OPTION)
def mb_down($DOWN; $grp; $chain; $inh; $set; $adm):
  ($DOWN[$grp] // [])[] as $e
  | select(($chain | index($e.member)) == null)
  | ([$e.member] + $chain) as $c
  | ($inh and $e.inherit) as $i | ($set and $e.set) as $s | ($adm or $e.admin) as $a
  | ({member: $e.member, chain: $c, inherits: $i, set: $s, admin: $a},
     mb_down($DOWN; $e.member; $c; $i; $s; $a));

# every role that $role is a member of, directly or through other roles, with what the route gives:
# priv = the privileges of that role can be used (inherited, or after SET ROLE to a role on the route),
# become = SET ROLE all the way to that role (attributes such as SUPERUSER and CREATEROLE are not inherited, only a SET ROLE gets them)
def mb_up($UP; $role; $chain; $p; $s):
  ($UP[$role] // [])[] as $e
  | select(($chain | index($e.grp)) == null)
  | ($chain + [$e.grp]) as $c
  | ($s and $e.set) as $s2
  | (($p and $e.inherit) or $s2) as $p2
  | ({target: $e.grp, chain: $c, priv: $p2, become: $s2},
     mb_up($UP; $e.grp; $c; $p2; $s2));

# all members of all roles: {role: [member, ...]} (roles with no visible member are left out; members hidden by role_exclude are not listed). $risky = role attributes to flag besides SUPERUSER and $full (lower case: createrole ...)
def members_all($f; $dbf; $inc; $exc; $full; $risky):
  ($f.roles | reduce .[] as $r ({}; .[$r.name] = $r)) as $R
  | ($f.memberships // []) as $M
  | (reduce $M[] as $e ({}; .[$e.grp] += [$e])) as $DOWN
  | (reduce $M[] as $e ({}; .[$e.member] += [$e])) as $UP
  | mb_granted($f; $dbf) as $G
  | (reduce ($f.sessions // [])[] as $s ({}; .[$s.user] = $s.count)) as $S
  | ($f.sessions_visible // false) as $seeall
  | ([$full[]?] | reduce .[] as $n ({}; .[$n] = true)) as $F
  | def seen($n): ($n | globmatch($inc; null)) and (($n | globmatch($exc; null)) | not);
    def via($c): ($c[1:-1] | join(" → ")) as $v | if $v == "" then "" else " via " + $v end;
    def flags($n):
      ($R[$n] // {}) as $r
      | [mb_up($UP; $n; [$n]; true; true)] as $up
      | def near(p): [$up[] | select(p)] | sort_by(.chain | length) | .[0];
        ( [ (if $r.super then "SUPERUSER" else empty end),
            (if $F[$n] then "\($n) (full access)" else empty end),
            ( near($F[.target] and .priv) as $x
              | if $x != null and ($F[$n] | not) then "\($x.target) member\(via($x.chain))" else empty end ),
            ( if $r.super then empty else
                near($R[.target].super and .become) as $x
                | if $x != null then "member of superuser \($x.target)\(via($x.chain))" else empty end end ),
            ( $risky[]? as $a
              | if $r.super then empty
                elif $r[$a] then ($a | ascii_upcase)
                else ( near($R[.target][$a] and .become) as $x
                       | if $x != null then "member of \($x.target) (\($a | ascii_upcase))\(via($x.chain))" else empty end ) end ) ]
        ) as $risky_flags
      | ( [ (if $r.login and ($r.expired // false) then "password expired \(($r.valid_until // "") | if test("^[0-9]{4}-[0-9]{2}-[0-9]{2}") then .[0:10] else . end)" else empty end),
            (if $r.login and $r.connlimit == 0 then "connection limit 0" else empty end),
            ( ($DOWN[$n] // []) | map(select(seen(.member))) | length) as $nm
              | if ($r.login | not) and ($r.predefined | not) and ($F[$n] | not) and seen($n) and $nm > 0 and ($G[$n] | not)
                then "NOLOGIN group, \($nm) member\(if $nm == 1 then "" else "s" end), no grants found" else empty end ]
        ) as $stale_flags
      | { risky: $risky_flags, stale: $stale_flags,
          connected_now: (if ($r.login | not) then ""
                          elif $S[$n] != null then "yes"
                          elif $seeall then "no"
                          else "unknown" end) };
    ( [ $M[] | .member ] | unique | reduce .[] as $n ({}; .[$n] = flags($n)) ) as $FL
  | reduce ($DOWN | keys[]) as $role ({};
      ( [mb_down($DOWN; $role; [$role]; true; true; false)]
        | group_by(.member)
        | map(select(seen(.[0].member)))
        | map( . as $paths | .[0].member as $n | ($R[$n] // {}) as $r
               | ($paths | map({chain: .chain, inherits: .inherits, set: .set, admin: .admin})
                          | sort_by([(.chain | length), (.chain | join(" → "))])) as $ps
               | ($ps | map(
                     (if (.chain | length) == 2 then "direct" else "via " + (.chain[1:-1] | join(" → ")) end) as $h
                     | ([(if .inherits then empty else "no INHERIT" end), (if .set then empty else "no SET" end)] | join(", ")) as $t
                     | if $t == "" then $h else "\($h) (\($t))" end) | join("; ")) as $how
               | ($ps | any(.[]; .admin)) as $adm
               | { member: $n,
                   member_type: (if $r.login then "login" else "group" end),
                   can_login: ($r.login // false),
                   how: $how,
                   routes: ($ps | map(.chain | join(" → "))),
                   direct: ($ps | any(.[]; (.chain | length) == 2)),
                   inherits: ($ps | any(.[]; .inherits)),
                   set: ($ps | any(.[]; .set)),
                   admin: ($adm or ($r.super // false)),
                   admin_note: (if $adm then "" elif ($r.super // false) then "superuser can grant any role" else "" end),
                   shortest: ($ps | map(.chain | length) | min) }
               + $FL[$n] )
        | sort_by([(if .direct then 0 else 1 end), .shortest, .member])
        | map(del(.shortest)) ) as $list
      | if ($list | length) > 0 then .[$role] = $list else . end );

# the summary of one role's members (the --members-of view)
def members_summary($list; $role):
  { role: $role, members: $list, count: ($list | length),
    logins: ($list | map(select(.can_login)) | length), groups: ($list | map(select(.can_login | not)) | length),
    direct: ($list | map(select(.direct)) | length), nested: ($list | map(select(.direct | not)) | length),
    risky: ($list | map(select(.risky | length > 0)) | length), stale: ($list | map(select(.stale | length > 0)) | length) };

# the other direction: every role that each role belongs to, directly or through other roles, one entry per target role.
# How the routes work is the same as for members (mb_up walks them): inherits = the privileges come without SET ROLE on some route,
# set = SET ROLE works all the way on some route, admin = ADMIN OPTION on a hop of some route (it can grant that membership on).
# risky = what the role gains through that target: SUPERUSER or a risky attribute (only a SET ROLE gets those), a full_access_role.
# Roles hidden by role_include / role_exclude are still listed as targets (memberships in excluded roles are still listed).
def mb_up_adm($UP; $role; $chain; $inh; $set; $adm):
  ($UP[$role] // [])[] as $e
  | select(($chain | index($e.grp)) == null)
  | ($chain + [$e.grp]) as $c
  | ($inh and $e.inherit) as $i | ($set and $e.set) as $s | ($adm or $e.admin) as $a
  | ({target: $e.grp, chain: $c, inherits: $i, set: $s, priv: ($i or $s), admin: $a},
     mb_up_adm($UP; $e.grp; $c; $i; $s; $a));
def belongs_all($f; $full; $risky):
  ($f.roles | reduce .[] as $r ({}; .[$r.name] = $r)) as $R
  | (reduce ($f.memberships // [])[] as $e ({}; .[$e.member] += [$e])) as $UP
  | ([$full[]?] | reduce .[] as $n ({}; .[$n] = true)) as $F
  | reduce ($UP | keys[]) as $role ({};
      . as $acc
      | ( [mb_up_adm($UP; $role; [$role]; true; true; false)]
          | group_by(.target)
          | map( .[0].target as $t | ($R[$t] // {}) as $r
                 | sort_by([(.chain | length), (.chain | join(" → "))]) as $ps
                 | ($ps | map(
                       (if (.chain | length) == 2 then "direct" else "via " + (.chain[1:-1] | join(" → ")) end) as $h
                       | ([(if .inherits then empty else "no INHERIT" end), (if .set then empty else "no SET" end)] | join(", ")) as $x
                       | if $x == "" then $h else "\($h) (\($x))" end) | join("; ")) as $how
                 | ($ps | any(.[]; .set)) as $set
                 | { role: $t,
                     role_type: (if $r.login then "login" else "group" end),
                     how: $how,
                     routes: ($ps | map(.chain | join(" → "))),
                     direct: ($ps | any(.[]; (.chain | length) == 2)),
                     inherits: ($ps | any(.[]; .inherits)),
                     set: $set,
                     admin: ($ps | any(.[]; .admin)),
                     risky: [ (if ($r.super // false) and $set then "SUPERUSER (by SET ROLE \($t))" else empty end),
                              (if $F[$t] and ($ps | any(.[]; .priv)) then "\($t) (full access)" else empty end),
                              ( $risky[]? as $a | if ($r.super // false) | not and ($r[$a] // false) and $set then "\($a | ascii_upcase) (by SET ROLE \($t))" else empty end ) ],
                     shortest: ($ps | map(.chain | length) | min) } )
          | sort_by([(if .direct then 0 else 1 end), .shortest, .role])
          | map(del(.shortest)) ) as $list
      | if ($list | length) > 0 then $acc | .[$role] = $list else $acc end );

# the summary of the roles one role belongs to (the --members-of view)
def belongs_summary($list):
  { belongs_to: $list, belongs_count: ($list | length),
    belongs_direct: ($list | map(select(.direct)) | length), belongs_nested: ($list | map(select(.direct | not)) | length),
    belongs_risky: ($list | map(select(.risky | length > 0)) | length) };
