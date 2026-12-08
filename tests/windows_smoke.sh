#!/usr/bin/env bash
# tests/windows_smoke.sh - runs pg_perms_inventory.sh against ONE real throw-away PostgreSQL server and checks what matters when the
# script runs under Git Bash on Windows (native psql.exe and jq.exe): no CR in names or reports, a password from --password, PGPASSWORD,
# ~/.pgpass or PGPASSFILE, Windows-style folders, UTF-8 role names, Excel-safe CSV, CR+LF settings files. It runs unchanged on Linux
# too, so the same checks show that Linux and Git Bash give the same results. CI runs it on windows-latest in Git Bash.
#
#   PG_BINDIR   bin folder of the PostgreSQL server (initdb, pg_ctl, psql); default: the newest /usr/lib/postgresql/*/bin
#   PG_PORT     port of the throw-away server (default 55440)
# Needs: bash, jq, awk, od and the PostgreSQL binaries. Everything lives in one temp folder that is removed at the end.
# shellcheck disable=SC2015
set -uo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
PORT=${PG_PORT:-55440}

# native PATH: a path in the form the Windows programs (initdb.exe, psql.exe) understand; unchanged on Linux
np() { if command -v cygpath >/dev/null 2>&1; then cygpath -m -- "$1"; else printf '%s' "$1"; fi; }
BIN=${PG_BINDIR:-}
if [[ -z "$BIN" ]]; then for d in /usr/lib/postgresql/*/bin; do [[ -x "$d/initdb" ]] && BIN=$d; done; fi
if [[ "$BIN" =~ ^[A-Za-z]:[\\/] ]] && command -v cygpath >/dev/null 2>&1; then BIN=$(cygpath -u -- "$BIN"); fi
[[ -n "$BIN" ]] || { echo "set PG_BINDIR to the bin folder of a PostgreSQL server" >&2; exit 1; }
EXE=""; [[ -f "$BIN/initdb.exe" ]] && EXE=.exe
for tool in initdb pg_ctl; do [[ -f "$BIN/$tool$EXE" ]] || { echo "missing $BIN/$tool$EXE" >&2; exit 1; }; done
export PATH="$BIN:$PATH"
for tool in jq awk od psql; do command -v "$tool" >/dev/null || { echo "missing $tool" >&2; exit 1; }; done

T=$(mktemp -d "${TMPDIR:-/tmp}/pg_perms_smoke.XXXXXX")
OUT=$T/out; WORK=$T/work; mkdir -p "$OUT" "$WORK"
cleanup() { pg_ctl -D "$(np "$T/data")" -m immediate stop >/dev/null 2>&1 || true; rm -rf -- "$T"; }
trap cleanup EXIT
unset PGHOST PGHOSTADDR PGPORT PGUSER PGDATABASE PGPASSWORD PGPASSFILE PGSERVICE PGSSLMODE PGOPTIONS AWS_PROFILE AWS_REGION AWS_DEFAULT_REGION
export PGPASSFILE=$T/does-not-exist

PASS=0; FAIL=0
ok()  { PASS=$((PASS + 1)); }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n' "$1" >&2; [[ -n "${2:-}" ]] && printf '      %s\n' "$2" >&2; }
# run NAME ARGS...: the script with the shipped settings plus sslmode off (the throw-away server has no TLS); out/err/rc kept in $OUT
run() { local n=$1; shift; ( cd "$WORK" && "$ROOT/pg_perms_inventory.sh" --conf "$T/smoke.conf" "$@" >"$OUT/$n.out" 2>"$OUT/$n.err" </dev/null; echo $? >"$OUT/$n.rc" ); }
rc() { cat "$OUT/$1.rc"; }
newest() { local f; for f in "$OUT/$1"/*."$2"; do [[ -f "$f" ]] && echo "$f"; done | tail -n1; }
# printed_paths NAME: the files a run printed under "Output (N files):"
printed_paths() { awk '/^Output \(/ {on=1; next} on && /^  / {sub(/^  /, ""); print; next} on {on=0}' "$OUT/$1.out"; }
has_cr() { [[ -n "$(tr -cd '\r' <"$1" | head -c1)" ]]; }

echo "== Windows? $(uname -s); bash $BASH_VERSION; jq $(jq --version); $(psql --version)"
if [[ "$(jq -n -r '"x"' | od -An -c)" == *'\r'* ]]; then echo "   this jq prints CR+LF"; else echo "   this jq prints LF only"; fi

echo "== starting a throw-away PostgreSQL on port $PORT"
SUPW="su-$RANDOM$RANDOM"; AUDPW="au-$RANDOM$RANDOM"
printf '%s\n' "$SUPW" >"$T/pw"
initdb -D "$(np "$T/data")" -U postgres -A scram-sha-256 --pwfile="$(np "$T/pw")" -E UTF8 --no-locale >"$T/initdb.log" 2>&1 || { cat "$T/initdb.log"; exit 1; }
printf "listen_addresses = '127.0.0.1'\nport = %s\npassword_encryption = scram-sha-256\n" "$PORT" >>"$T/data/postgresql.conf"
command -v cygpath >/dev/null 2>&1 || printf "unix_socket_directories = '%s'\n" "$T" >>"$T/data/postgresql.conf"   # Windows has no socket folder
printf 'host all all 127.0.0.1/32 scram-sha-256\nhost all all ::1/128 reject\n' >"$T/data/pg_hba.conf"
pg_ctl -D "$(np "$T/data")" -l "$(np "$T/server.log")" -w start >"$T/start.log" 2>&1 || { cat "$T/start.log" "$T/server.log"; exit 1; }
mkdir -p "$T/ts"
export PGPASSWORD=$SUPW
sql() { psql -X -q -h 127.0.0.1 -p "$PORT" -U postgres -d postgres -v ON_ERROR_STOP=1 "$@"; }
sql -v tag=a -v audit_pw="$AUDPW" -v tsdir="$(np "$T/ts")" -f "$ROOT/tests/fixture.sql" >"$T/fixture.log" 2>&1 || { cat "$T/fixture.log"; exit 1; }
sql -f "$ROOT/tests/fixture_members.sql" >"$T/fixture_members.log" 2>&1 || { cat "$T/fixture_members.log"; exit 1; }
# a role with a name that is not ASCII, with a grant in orders: it must come back as UTF-8, not as ?? or a garbled name
# (a file, not -c: a Windows command line carries the system code page, a file carries the UTF-8 bytes as they are)
printf 'CREATE ROLE "smoke_ü" NOLOGIN;\nGRANT "smoke_ü" TO mt_deep;\n' >"$T/utf8_role.sql"
printf 'GRANT SELECT ON TABLE public.orders TO "smoke_ü";\n' >"$T/utf8_grant.sql"
PGCLIENTENCODING=UTF8 sql -f "$(np "$T/utf8_role.sql")" >/dev/null && PGCLIENTENCODING=UTF8 sql -d orders -f "$(np "$T/utf8_grant.sql")" >/dev/null || { echo "cannot create the UTF-8 test role" >&2; exit 1; }
unset PGPASSWORD

SRV=127.0.0.1:$PORT
sed 's/^sslmode = .*/sslmode = disable/' "$ROOT/pg_perms_inventory.conf" >"$T/smoke.conf"

echo "== password from PGPASSWORD, full inventory of every database"
PGPASSWORD=$AUDPW run full --server "$SRV" --all-dbs -o "$OUT/full"
[[ $(rc full) == 5 ]] && ok || bad "run exits 5 (two databases cannot be checked, by design of the fixture)" "rc=$(rc full) $(tail -n 3 "$OUT/full.err")"
! grep -q 'internal check failed' "$OUT/full.err" && ok || bad "no 'internal check failed'" "$(grep -m1 'internal check' "$OUT/full.err")"
grep -q 'databases: 3 checked (billing, orders, postgres)' "$OUT/full.err" && ok || bad "the log names the three checked databases without a stray character" "$(grep -m1 'databases:' "$OUT/full.err" | od -c | head -n 3)"
n=0; while IFS= read -r f; do n=$((n + 1)); [[ -s "$f" ]] && ok || bad "the printed path exists: $f"; done < <(printed_paths full)
[[ $n == 3 ]] && ok || bad "three output files are printed (csv, html, txt)" "found $n"
CSV=$(newest full csv); HTML=$(newest full html); TXT=$(newest full txt)
[[ "$(head -c3 "$CSV" | od -An -tx1 | tr -d ' ')" == efbbbf ]] && ok || bad "the CSV starts with a UTF-8 byte order mark (Excel)"
for f in "$CSV" "$HTML" "$TXT" "$OUT/full.out" "$OUT/full.err"; do has_cr "$f" && bad "no CR in ${f##*/}" || ok; done
grep -q "\"=\"\"$PORT\"\"\"" "$CSV" && ok || bad "the port is written as =\"$PORT\" in the CSV (Excel keeps it as text)" "$(awk 'NR==2' "$CSV" | head -c 200)"
grep -q 'app_user → app_rw → app_owner' "$CSV" && ok || bad "an access path with arrows (UTF-8) is in the CSV"
grep -q 'smoke_ü' "$CSV" && grep -q 'smoke_ü' "$HTML" && grep -q 'smoke_ü' "$TXT" && ok || bad "the role smoke_ü (non-ASCII) is in the CSV, HTML and text report"
grep -q 'permission denied' "$TXT" && ok || bad "the reason a database was not checked is in the text report"
[[ "$(awk 'END {print NR}' "$CSV")" -gt 100 ]] && ok || bad "the CSV holds the inventory (more than 100 lines)" "$(awk 'END {print NR}' "$CSV")"

echo "== the other ways to give the password"
run pwopt --server "$SRV" --db orders --password "$AUDPW" -o "$OUT/pwopt"
[[ $(rc pwopt) == 0 ]] && ok || bad "--password VALUE works" "rc=$(rc pwopt) $(tail -n 2 "$OUT/pwopt.err")"
mkdir -p "$T/home"; printf '127.0.0.1:%s:*:secaudit_ro:%s\n' "$PORT" "$AUDPW" >"$T/home/.pgpass"; chmod 600 "$T/home/.pgpass"
if command -v cygpath >/dev/null 2>&1; then   # on Linux libpq finds ~/.pgpass by itself and ignores a changed $HOME; on Windows the script points psql.exe at it
    ( unset PGPASSFILE; HOME=$T/home; run pgpass_home --server "$SRV" --db orders -o "$OUT/pgpass_home" )
    [[ $(rc pgpass_home) == 0 ]] && ok || bad "a password from ~/.pgpass works (psql.exe is pointed at it)" "rc=$(rc pgpass_home) $(tail -n 2 "$OUT/pgpass_home.err")"
fi
PGPASSFILE=$T/home/.pgpass run pgpass_env --server "$SRV" --db orders -o "$OUT/pgpass_env"
[[ $(rc pgpass_env) == 0 ]] && ok || bad "PGPASSFILE written as a Git Bash path works" "rc=$(rc pgpass_env) $(tail -n 2 "$OUT/pgpass_env.err")"
run nopw --server "$SRV" --db orders -o "$OUT/nopw"
[[ $(rc nopw) -ge 3 ]] && ok || bad "no password at all: the run fails (and psql does not wait for a prompt)" "rc=$(rc nopw)"
has_cr "$OUT/nopw.err" && bad "the error of a failed login has no CR" || ok
run pwask --server "$SRV" --db orders --password -o "$OUT/pwask"
[[ $(rc pwask) == 1 ]] && grep -q 'no terminal' "$OUT/pwask.err" && ok || bad "--password without a value and without a terminal exits 1 with a clear message"
PGPASSWORD=wrong run badpw --server "$SRV" --db orders -o "$OUT/badpw"
[[ $(rc badpw) -ge 3 ]] && grep -q 'password authentication failed' "$OUT/badpw.err" && ok || bad "a wrong password: exit 3 or more, with the server's words" "rc=$(rc badpw) $(tail -n 2 "$OUT/badpw.err")"
! grep -q "$AUDPW" "$OUT/badpw.err" "$OUT/badpw.out" && ok || bad "no password is printed"

echo "== role members"
PGPASSWORD=$AUDPW run mem --server "$SRV" --db orders --members-of mt_target -o "$OUT/mem"
[[ $(rc mem) == 0 ]] && ok || bad "--members-of mt_target exits 0" "rc=$(rc mem) $(tail -n 2 "$OUT/mem.err")"
MCSV=$(newest mem csv)
grep -q 'mt_deep' "$MCSV" && grep -q 'mt_expired' "$MCSV" && ok || bad "members, direct and through other roles, are in the CSV"
has_cr "$MCSV" && bad "no CR in the members CSV" || ok
PGPASSWORD=$AUDPW run memu --server "$SRV" --db orders --members-of "smoke_ü" -o "$OUT/memu"
[[ $(rc memu) == 0 ]] && ok || bad "--members-of with a role name that is not ASCII exits 0" "rc=$(rc memu) $(tail -n 2 "$OUT/memu.err")"

PGPASSWORD=$AUDPW run memrv --server "$SRV" --db orders --members-of rv_login -o "$OUT/memrv"
[[ $(rc memrv) == 0 ]] && ok || bad "--members-of a login (the roles it belongs to) exits 0" "rc=$(rc memrv) $(tail -n 2 "$OUT/memrv.err")"
RCSV=$(newest memrv csv); RTXT=$(newest memrv txt)
grep -q '"rv_g2","rv_login","login","yes","via rv_g1",' "$RCSV" && grep -q '"belongs_to","yes"$' "$RCSV" && ok || bad "the roles a login belongs to are in the CSV (direction belongs_to)"
grep -q '^Roles rv_login belongs to$' "$RTXT" && ok || bad "the text report lists the roles a login belongs to"
has_cr "$RCSV" && bad "no CR in the belongs-to CSV" || ok
has_cr "$RTXT" && bad "no CR in the belongs-to text report" || ok
grep -q '"rv_g1":{"m":\[{' "$HTML" && grep -q '"b":\[{"role":"rv_g2"' "$HTML" && ok || bad "the full HTML carries both lists of rv_g1 as data"
! grep -q $'\r' <(grep -m1 '^var PGDATA' "$HTML") && ok || bad "no CR in the HTML row data"

echo "== folders and settings typed the Windows way"
if command -v cygpath >/dev/null 2>&1; then
    WIN_OUT=$(cygpath -m -- "$OUT/win_out")
    PGPASSWORD=$AUDPW run winout --server "$SRV" --db orders -o "$WIN_OUT"
    [[ $(rc winout) == 0 && -n "$(newest win_out csv)" ]] && ok || bad "-o C:/folder works" "rc=$(rc winout) $(tail -n 2 "$OUT/winout.err")"
    grep -q '^Windows folder: [A-Za-z]:' "$OUT/winout.out" && ok || bad "the Windows form of the output folder is printed" "$(grep -m1 Windows "$OUT/winout.out")"
    WIN_OUT2=$(cygpath -w -- "$OUT/win_out2")
    PGPASSWORD=$AUDPW run winout2 --server "$SRV" --db orders -o "$WIN_OUT2"
    [[ $(rc winout2) == 0 && -n "$(newest win_out2 csv)" ]] && ok || bad "-o C:\\folder works" "rc=$(rc winout2) $(tail -n 2 "$OUT/winout2.err")"
    WIN_CONF=$(cygpath -w -- "$T/smoke.conf")
    PGPASSWORD=$AUDPW run winconf --conf "$WIN_CONF" --server "$SRV" --db orders -o "$OUT/winconf"
    [[ $(rc winconf) == 0 ]] && ok || bad "--conf C:\\file works" "rc=$(rc winconf) $(tail -n 2 "$OUT/winconf.err")"
else
    echo "   (not Git Bash: the C:\\ path checks are skipped)"
fi
sed 's/$/\r/' "$T/smoke.conf" >"$T/crlf.conf"
if ( cd "$WORK" && "$ROOT/pg_perms_inventory.sh" --conf "$T/crlf.conf" --check-conf >"$OUT/crlf_conf.out" 2>&1 ); then ok; else bad "a settings file with CR+LF line ends is read"; fi
printf '%s\r\n' "$SRV" >"$T/servers_crlf.txt"
PGPASSWORD=$AUDPW run multi --servers-file "$T/servers_crlf.txt" --db orders -o "$OUT/multi"
[[ $(rc multi) == 0 ]] && ok || bad "a servers file with CR+LF line ends works (one server, combined report)" "rc=$(rc multi) $(tail -n 2 "$OUT/multi.err")"
PGPASSWORD=$AUDPW run dbg --server "$SRV" --db orders --debug -o "$OUT/dbg"
[[ $(rc dbg) == 0 ]] && ok || bad "--debug works" "rc=$(rc dbg) $(tail -n 2 "$OUT/dbg.err")"
DBGDIR=""; for d in "$OUT"/dbg/debug_*; do [[ -d "$d" ]] && DBGDIR=$d; done
if [[ -n "$DBGDIR" ]]; then
    has_cr "$DBGDIR/scope.json" && bad "no CR in the debug scope.json" || ok
    has_cr "$DBGDIR/versions.txt" && bad "no CR in the debug versions.txt" || ok
    [[ "$(jq -c . "$DBGDIR/scope.json")" == '["orders"]' ]] && ok || bad "debug scope.json is [\"orders\"]"
else bad "--debug writes a debug folder"; fi

echo
echo "RESULT: $PASS passed, $FAIL failed"
if (( FAIL )); then
    echo "--- last lines of the failing runs' stderr"
    for f in "$OUT"/*.err; do [[ -s "$f" ]] && { echo "[${f##*/}]"; tail -n 3 "$f"; }; done
fi
[[ $FAIL == 0 ]]
