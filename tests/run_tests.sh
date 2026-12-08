#!/usr/bin/env bash
# tests/run_tests.sh - runs pg_perms_inventory.sh against TWO real throw-away PostgreSQL servers on two different ports,
# with simulated Aurora / RDS roles (tests/fixture.sql). Each server has its own login password, so a run that mixed
# the ports up would fail. Everything lives in a temp folder that is removed at the end. Nothing here touches a real server.
#
# Needs: psql, jq, python3, openssl and PostgreSQL server binaries (initdb, pg_ctl, postgres).
#   PG_BINDIR     bin folder of the server for port A   (default: the newest /usr/lib/postgresql/*/bin or /workspace/pgbin)
#   PG_BINDIR_B   bin folder of the server for port B   (default: same as PG_BINDIR; use another major version to test two)
#   PG_PORT_A / PG_PORT_B   ports (default 55432 / 55433)
#   PYTHON_PLAYWRIGHT / CHROME   optional browser check of the HTML (python with playwright, path of chrome)
#   KEEP=1        leave the servers running after the tests and print how to connect (for debugging)
# 'cmd && ok || bad': ok() always succeeds, so the A && B || C form behaves like if-then-else here; ls -t picks the newest report.
# shellcheck disable=SC2015,SC2012
set -uo pipefail
ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)

find_bindir() {
    local d
    for d in /usr/lib/postgresql/*/bin /workspace/pgbin/root/usr/lib/postgresql/*/bin; do
        [[ -x "$d/initdb" ]] && best=$d
    done
    printf '%s' "${best:-}"
}
BINDIR_A=${PG_BINDIR:-$(find_bindir)}
BINDIR_B=${PG_BINDIR_B:-$BINDIR_A}
PORT_A=${PG_PORT_A:-55432}
PORT_B=${PG_PORT_B:-55433}
for d in "$BINDIR_A" "$BINDIR_B"; do
    for tool in initdb pg_ctl postgres; do
        [[ -x "$d/$tool" ]] || { echo "Missing $d/$tool: install a PostgreSQL server or set PG_BINDIR" >&2; exit 1; }
    done
done
for tool in psql jq python3 openssl; do command -v "$tool" >/dev/null || { echo "Missing $tool" >&2; exit 1; }; done

T=$(mktemp -d "${TMPDIR:-/tmp}/pg_perms_test.XXXXXX")
OUT=$T/out; WORK=$T/work; mkdir -p "$OUT" "$WORK"
# decoy files: if a pattern such as pg_* or rds* were expanded by the shell, these names would leak into the report
touch "$WORK/pg_decoy.txt" "$WORK/rds_decoy.txt" "$WORK/rdsadmin" "$WORK/app_decoy.txt" "$WORK/reporting_decoy.txt" "$WORK/public"
stop_servers() {
    "$BINDIR_A/pg_ctl" -D "$T/data_a" -m immediate stop >/dev/null 2>&1 || true
    "$BINDIR_B/pg_ctl" -D "$T/data_b" -m immediate stop >/dev/null 2>&1 || true
}
cleanup() { if [[ -z "${KEEP:-}" ]]; then stop_servers; rm -rf -- "$T"; fi; }
trap cleanup EXIT
unset PGHOST PGHOSTADDR PGPORT PGUSER PGDATABASE PGPASSWORD PGPASSFILE PGSERVICE PGSSLMODE PGOPTIONS AWS_PROFILE AWS_REGION AWS_DEFAULT_REGION
export PGPASSFILE=/nonexistent/pgpass   # nothing from the real home folder leaks into the tests

PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); }
bad()  { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n' "$1" >&2; [[ -n "${2:-}" ]] && printf '      %s\n' "$2" >&2; }
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then ok; else bad "$d"; fi; }
# csvj FILE: the CSV as a JSON list of objects (UTF-8 BOM removed)
csvj() { python3 -c 'import csv,json,sys; print(json.dumps(list(csv.DictReader(open(sys.argv[1], newline="", encoding="utf-8-sig")))))' "$1"; }
# jqok DESC FILE JQ_EXPR: the CSV in FILE, as a list of objects, must satisfy the jq expression
jqok() { local d=$1 f=$2 e=$3; if csvj "$f" | jq -e "$e" >/dev/null 2>&1; then ok; else bad "$d" "jq: $e"; fi; }
# run NAME ARGS...: run the script (from a folder with decoy files), keep stdout / stderr / exit code in $OUT/NAME.*
run() { local n=$1; shift; ( cd "$WORK" && "$ROOT/pg_perms_inventory.sh" "$@" >"$OUT/$n.out" 2>"$OUT/$n.err" </dev/null; echo $? >"$OUT/$n.rc" ); }
rc()  { cat "$OUT/$1.rc"; }
newest() { ls -t "$OUT"/"$1"/*."$2" 2>/dev/null | head -n1; }
version_of() { "$1/postgres" --version | sed -E 's/^[^0-9]*([0-9]+(\.[0-9]+)?).*/\1/'; }

# ---------------------------------------------------------------------------- throw-away servers
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj /CN=localhost -keyout "$T/server.key" -out "$T/server.crt" >/dev/null 2>&1
chmod 600 "$T/server.key"
PW_A="pwA-$RANDOM$RANDOM"; PW_B="pwB-$RANDOM$RANDOM"
# start_server TAG BINDIR PORT PASSWORD
start_server() {
    local tag=$1 bin=$2 port=$3 pw=$4 data=$T/data_$1 sock=$T/sock_$1
    mkdir -p "$sock" "$T/ts_$tag"
    "$bin/initdb" -D "$data" -U postgres --no-locale -E UTF8 --auth-local=trust --auth-host=scram-sha-256 >"$T/init_$tag.log" 2>&1 || { cat "$T/init_$tag.log"; exit 1; }
    cat >>"$data/postgresql.conf" <<CONF
listen_addresses = '127.0.0.1'
port = $port
unix_socket_directories = '$sock'
ssl = on
ssl_cert_file = '$T/server.crt'
ssl_key_file = '$T/server.key'
password_encryption = scram-sha-256
log_statement = 'all'
log_line_prefix = '%u|%d|'
CONF
    printf 'local all all trust\nhostssl all all 127.0.0.1/32 scram-sha-256\nhost all all 127.0.0.1/32 reject\n' >"$data/pg_hba.conf"
    "$bin/pg_ctl" -D "$data" -l "$T/server_$tag.log" -w start >/dev/null 2>&1 || { cat "$T/server_$tag.log"; exit 1; }
    psql -X -q -h "$sock" -p "$port" -U postgres -d postgres -v ON_ERROR_STOP=1 -v tag="$tag" -v audit_pw="$pw" -v tsdir="$T/ts_$tag" -f "$ROOT/tests/fixture.sql" >"$T/fixture_$tag.log" 2>&1 \
        || { echo "fixture failed on $tag:"; cat "$T/fixture_$tag.log"; exit 1; }
}
echo "== starting PostgreSQL $(version_of "$BINDIR_A") on port $PORT_A and $(version_of "$BINDIR_B") on port $PORT_B"
start_server a "$BINDIR_A" "$PORT_A" "$PW_A"
start_server b "$BINDIR_B" "$PORT_B" "$PW_B"
VER_A=$(version_of "$BINDIR_A"); VER_B=$(version_of "$BINDIR_B")
MAJOR_A=${VER_A%%.*}; MAJOR_B=${VER_B%%.*}
# one .pgpass for both servers: the port decides which password applies
PGPASS=$T/pgpass; : >"$PGPASS"
printf '127.0.0.1:%s:*:secaudit_ro:%s\n127.0.0.1:%s:*:secaudit_ro:%s\n' "$PORT_A" "$PW_A" "$PORT_B" "$PW_B" >"$PGPASS"
chmod 600 "$PGPASS"
export PGPASSFILE=$PGPASS

if [[ -n "${KEEP:-}" && -n "${KEEP_ONLY:-}" ]]; then
    echo "servers kept in $T"; echo "A: 127.0.0.1:$PORT_A  B: 127.0.0.1:$PORT_B  login secaudit_ro  PGPASSFILE=$PGPASS"
    exit 0
fi

SRV_A=127.0.0.1:$PORT_A; SRV_B=127.0.0.1:$PORT_B
CONF=$ROOT/pg_perms_inventory.conf
# conf_with NAME KEY=VALUE...: a copy of the shipped settings file with some values changed -> $T/NAME.conf
conf_with() {
    local n=$1 kv k v; shift; cp "$CONF" "$T/$n.conf"
    for kv in "$@"; do k=${kv%%=*}; v=${kv#*=}; sed -i "s|^$k =.*|$k = $v|" "$T/$n.conf"; done
}
# list the paths a run printed after "Output (N files):"
printed_paths() { awk '/^Output \(/ {on=1; next} on && /^  \// {sub(/^  /, ""); print}' "$OUT/$1.out"; }

echo "== settings file and command line"
run help --help;              [[ $(rc help) == 0 ]] && ok || bad "--help exits 0"
grep -q -- '--server' "$OUT/help.out" && ok || bad "--help documents --server"
run ver --version;            [[ $(rc ver) == 0 ]] && ok || bad "--version exits 0"
run noargs;                   [[ $(rc noargs) == 1 ]] && ok || bad "no arguments exits 1" "rc=$(rc noargs)"
run nodb --server "$SRV_A";   [[ $(rc nodb) == 1 ]] && ok || bad "--server without --db / --all-dbs exits 1"
run both --server "$SRV_A" --db orders --all-dbs; [[ $(rc both) == 1 ]] && ok || bad "--db with --all-dbs exits 1"
run pwopt --server "$SRV_A" --db orders --pwd x; [[ $(rc pwopt) == 1 ]] && ok || bad "--pwd (not an option of this script) is refused"
run pwprompt_none --server "$SRV_A" --db orders --password; [[ $(rc pwprompt_none) == 1 ]] && grep -q 'no terminal' "$OUT/pwprompt_none.err" && ok || bad "--password without a value and without a terminal exits 1 with a clear message" "$(head -c 200 "$OUT/pwprompt_none.err")"
run pwempty --server "$SRV_A" --db orders --password ""; [[ $(rc pwempty) == 1 ]] && grep -q 'empty' "$OUT/pwempty.err" && ok || bad "an empty --password value exits 1"
run badport --server 127.0.0.1:99999 --db orders; [[ $(rc badport) == 1 ]] && ok || bad "port 99999 is refused"
run textport --server 127.0.0.1:abc --db orders;  [[ $(rc textport) == 1 ]] && ok || bad "port abc is refused"
run twoports --server "$SRV_A" --port "$PORT_B" --db orders; [[ $(rc twoports) == 1 ]] && ok || bad "HOST:PORT and a different --port is refused"
run skipped --server "$SRV_A" --db rdsadmin; [[ $(rc skipped) == 1 ]] && ok || bad "a database in skip_databases is refused"
conf_with badtimeout statement_timeout=abc
run c_bad --conf "$T/badtimeout.conf" --check-conf; [[ $(rc c_bad) == 2 ]] && ok || bad "bad statement_timeout exits 2" "rc=$(rc c_bad)"
grep -q statement_timeout "$OUT/c_bad.err" && ok || bad "the error names the setting"
grep -v '^statement_timeout' "$CONF" >"$T/missing.conf"
run c_missing --conf "$T/missing.conf" --check-conf; [[ $(rc c_missing) == 2 ]] && ok || bad "a missing setting exits 2"
{ cat "$CONF"; echo "surprise = 1"; } >"$T/unknown.conf"
run c_unknown --conf "$T/unknown.conf" --check-conf; [[ $(rc c_unknown) == 2 ]] && ok || bad "an unknown setting exits 2"
{ cat "$CONF"; echo 'default_port = 1'; } >"$T/twice.conf"
run c_twice --conf "$T/twice.conf" --check-conf; [[ $(rc c_twice) == 2 ]] && ok || bad "a setting given twice exits 2"
# shellcheck disable=SC2016  # the $( ) must stay literal: it is the injection attempt
conf_with cmd 'login=$(touch /tmp/pg_perms_pwned)'
run c_cmd --conf "$T/cmd.conf" --check-conf; [[ ! -e /tmp/pg_perms_pwned ]] && ok || { bad "the settings file must never be run as code"; rm -f /tmp/pg_perms_pwned; }
run c_ok --check-conf --server "$SRV_B" --db orders;    [[ $(rc c_ok) == 0 ]] && ok || bad "--check-conf exits 0 for the shipped file"
grep -q "$PORT_B" "$OUT/c_ok.out" && ok || bad "--check-conf shows the port from --server"
run c_port --check-conf --port 6543 --server myhost --db orders; grep -q 6543 "$OUT/c_port.out" && ok || bad "--port overrides default_port"
conf_with iamsslcheck auth=iam sslmode=disable
run c_iamssl --conf "$T/iamsslcheck.conf" --check-conf; [[ $(rc c_iamssl) == 2 ]] && ok || bad "auth = iam with sslmode disable exits 2"

echo "== server A, every database (port $PORT_A, PostgreSQL $VER_A)"
run a --server "$SRV_A" --all-dbs -o "$OUT/a"
[[ $(rc a) == 5 ]] && ok || bad "run on A exits 5 (some databases not checked)" "rc=$(rc a) $(head -c 300 "$OUT/a.err")"
CSV_A=$(newest a csv); HTML_A=$(newest a html); TXT_A=$(newest a txt)
[[ -n "$CSV_A" && -n "$HTML_A" && -n "$TXT_A" ]] && ok || bad "A wrote csv, html and txt"
mapfile -t PRINTED < <(printed_paths a)
[[ ${#PRINTED[@]} == 3 ]] && ok || bad "the run prints 3 output paths" "${PRINTED[*]}"
allabs=1; for f in "${PRINTED[@]}"; do [[ "$f" == /* && -s "$f" ]] || allabs=0; done
[[ $allabs == 1 ]] && ok || bad "printed paths are absolute and the files exist"
grep -q "^Output (3 files):" "$OUT/a.out" && ok || bad "the output list has a heading with the file count"
case "$CSV_A" in *"127-0-0-1-$PORT_A"*) ok ;; *) bad "the file name carries the port" "$CSV_A" ;; esac
[[ $(head -c 3 "$CSV_A" | od -An -tx1 | tr -d ' \n') == efbbbf ]] && ok || bad "CSV starts with a UTF-8 BOM (Excel shows the arrows right)"
head -n1 "$CSV_A" | grep -q '^.\?"server","port","database","level"' && ok || bad "CSV header starts with server, port, database, level"
! grep -qi 'region' "$CSV_A" && ok || bad "no region noise in the CSV"
jqok "every CSV row names the port" "$CSV_A" "all(.[]; .port == \"=\\\"$PORT_A\\\"\")"
jqok "CSV has every level" "$CSV_A" '(map(.level) | unique) == ["database","default","fdw","object","schema","server"]'
N_ROLES=$(psql -X -At -h "$T/sock_a" -p "$PORT_A" -U postgres -d postgres -c "SELECT count(*) FROM pg_roles WHERE rolname !~ '^(rds|pg_)'")
jqok "a role ATTRIBUTES row per listed role ($N_ROLES)" "$CSV_A" "[.[] | select(.privilege==\"ATTRIBUTES\")] | length == $N_ROLES"
jqok "rds* and pg_* roles are not listed as grantees" "$CSV_A" 'all(.[]; (.grantee | test("^(=\"|)(rds|pg_)") | not))'
jqok "rdsadmin never appears as a grantee" "$CSV_A" 'all(.[]; .grantee != "rdsadmin")'
jqok "the rds_superuser membership is still shown on the member" "$CSV_A" 'any(.[]; .object_type=="role_membership" and .object=="rds_superuser" and .grantee=="dba_manideep")'
jqok "a predefined role membership is shown" "$CSV_A" 'any(.[]; .object=="pg_read_all_settings" and .grantee=="secaudit_ro")'
jqok "tablespace CREATE is listed" "$CSV_A" 'any(.[]; .object_type=="tablespace" and .grantee=="app_rw" and .privilege=="CREATE")'
jqok "a masked role setting shows ********" "$CSV_A" 'any(.[]; .object=="app.api_token" and (.notes|test("value=\\*{8}")))'
jqok "an unmasked role setting shows its value" "$CSV_A" 'any(.[]; .object=="work_mem" and .grantee=="etl_svc" and (.notes|test("value=128MB")))'
jqok "a database-only setting names its database" "$CSV_A" 'any(.[]; .object=="search_path" and .database=="orders" and (.notes|test("applies only in database orders")))'
jqok "CONNECT and TEMP are grouped on one row" "$CSV_A" 'any(.[]; .database=="billing" and .grantee=="app_rw" and .access_path=="direct" and .privilege=="CONNECT, TEMP")'
jqok "the database owner is listed once per database" "$CSV_A" '[.[] | select(.database=="orders" and .level=="database" and .privilege=="OWNER")] | length == 1'
jqok "PUBLIC is shown" "$CSV_A" 'any(.[]; .database=="orders" and .grantee=="PUBLIC" and .privilege=="CONNECT, TEMP")'
jqok "billing has no PUBLIC row on the database" "$CSV_A" 'all(.[]; (.database=="billing" and .level=="database" and .grantee=="PUBLIC") | not)'
jqok "an owner-role member gets ALL once, with its chain" "$CSV_A" 'any(.[]; .database=="orders" and .grantee=="app_user" and .privilege=="ALL" and .access_path=="app_user → app_rw → app_owner")'
jqok "a member of rds_superuser has full access" "$CSV_A" 'any(.[]; .database=="orders" and .grantee=="dba_manideep" and .privilege=="ALL" and .access_path=="dba_manideep → rds_superuser")'
jqok "a NOINHERIT member is not effective and needs SET ROLE" "$CSV_A" 'any(.[]; .database=="billing" and .grantee=="report_user" and .effective=="no" and .needs_set_role=="yes" and .access_path=="report_user → app_ro")'
jqok "databases not connectable are marked NOT CHECKED" "$CSV_A" '[.[] | select(.notes|test("NOT CHECKED")) | .database] | unique == ["parked","reporting"]'
jqok "only the databases that were not checked are marked" "$CSV_A" 'all(.[]; (.notes | test("NOT CHECKED")) == (.database | IN("parked","reporting")))'
jqok "the reason for not checked is given" "$CSV_A" 'any(.[]; .database=="reporting" and (.notes|test("permission denied")))'
jqok "this server's own role is listed" "$CSV_A" 'any(.[]; .grantee=="role_only_on_a")'
jqok "no role of the other server" "$CSV_A" 'all(.[]; .grantee != "role_only_on_b")'
if (( MAJOR_A >= 16 )); then
    jqok "PG16: a membership without INHERIT is not effective, with SET it needs SET ROLE" "$CSV_A" 'any(.[]; .database=="billing" and .grantee=="etl_svc" and .access_path=="etl_svc → app_ro" and .effective=="no" and .needs_set_role=="yes")'
    jqok "PG16: membership shows admin, inherit and set" "$CSV_A" 'any(.[]; .object=="app_ro" and .grantee=="etl_svc" and (.notes|test("inherit_option=no; set_option=yes")))'
fi
if (( MAJOR_A >= 15 )); then
    jqok "PG15+: parameter grants are listed" "$CSV_A" 'any(.[]; .object_type=="parameter" and .object=="work_mem" and .grantee=="dba_manideep" and .privilege=="SET")'
    jqok "superusers are not repeated on every parameter" "$CSV_A" 'all(.[]; (.object_type=="parameter" and .grantee=="postgres") | not)'
else
    jqok "before PG15 there are no parameter rows" "$CSV_A" 'all(.[]; .object_type != "parameter")'
fi
# Excel safety, read from the raw file so the quoting itself is checked
grep -q '"="=HYPERLINK' "$CSV_A" && bad "a role name starting with = must not reach Excel as a formula" || ok
grep -q '"=""=HYPERLINK' "$CSV_A" && ok || bad "a role name starting with = is written as =\"...\""
grep -q '"=""-lead"""' "$CSV_A" && ok || bad "a name starting with - is protected"
grep -q '"=""0123"""' "$CSV_A" && ok || bad "a name that looks like a number keeps its leading zero"
# secrets, decoys, hostile names in every output
for f in "$CSV_A" "$HTML_A" "$TXT_A" "$OUT/a.out" "$OUT/a.err"; do
    b=${f##*/}
    ! grep -q -e '-VALUE' "$f" && ok || bad "no secret value (role setting, option, user mapping password) may appear ($b)"
    ! grep -q -e 'billing_etl' -e 'ro_remote' "$f" && ok || bad "the remote user of a user mapping the login cannot read must not appear ($b)"
    ! grep -q -e "$PW_A" -e "$PW_B" "$f" && ok || bad "the login password must not appear ($b)"
    ! grep -q -e 'pg_decoy.txt' -e 'rds_decoy.txt' -e 'app_decoy.txt' "$f" && ok || bad "file names from the working folder must not leak into the output: a * pattern was expanded ($b)"
done
! grep -q '<script>alert' "$HTML_A" && ok || bad "a role name containing <script> is escaped in the HTML"
grep -q '&lt;script&gt;alert(1)&lt;/script&gt;' "$HTML_A" && ok || bad "the escaped name is shown in the HTML"
grep -q 'data-theme-btn="auto"' "$HTML_A" && grep -q 'data-theme-btn="light"' "$HTML_A" && grep -q 'data-theme-btn="dark"' "$HTML_A" && ok || bad "HTML has Auto / Light / Dark"
for id in f-role f-level f-db f-text; do grep -q "id=\"$id\"" "$HTML_A" && ok || bad "HTML has the filter $id"; done
grep -q "127.0.0.1:$PORT_A" "$HTML_A" && ok || bad "HTML shows the server as host:port"
[[ $(grep -o 'class="dbpick"' "$HTML_A" | wc -l) -ge 5 ]] && ok || bad "HTML has a clickable row for each of the 5 databases"
grep -q 'Not checked' "$HTML_A" && ok || bad "HTML marks the databases that were not checked"
! grep -qE '(src|href)="https?://' "$HTML_A" && ok || bad "HTML is self-contained (no external files)"
grep -q 'Roles:' "$TXT_A" && grep -q 'NOT CHECKED' "$TXT_A" && ok || bad "TXT has the scope and the not-checked marker"
mapfile -t TXTLONG < <(awk 'length($0) > 0' "$TXT_A" | head -3); [[ ${#TXTLONG[@]} -ge 1 ]] && ok || bad "TXT is not empty"

echo "== schema level"
jqok "schema: every schema of orders has an OWNER row, once" "$CSV_A" '[.[] | select(.database=="orders" and .level=="schema" and .privilege=="OWNER")] | length == 5'
jqok "schema: reporting is owned by app_owner" "$CSV_A" 'any(.[]; .level=="schema" and .database=="orders" and .object=="reporting" and .grantee=="app_owner" and .privilege=="OWNER")'
jqok "schema: USAGE and CREATE are grouped on one row" "$CSV_A" 'any(.[]; .level=="schema" and .object=="reporting" and .grantee=="app_rw" and .access_path=="direct" and .privilege=="CREATE, USAGE")'
jqok "schema: members of the owner role get ALL once, with the chain" "$CSV_A" 'any(.[]; .level=="schema" and .database=="orders" and .object=="reporting" and .grantee=="app_user" and .privilege=="ALL" and .access_path=="app_user → app_rw → app_owner")'
jqok "schema: a NOINHERIT member is not effective and needs SET ROLE" "$CSV_A" 'any(.[]; .level=="schema" and .object=="reporting" and .grantee=="report_user" and .effective=="no" and .needs_set_role=="yes" and .access_path=="report_user → app_ro")'
jqok "schema: PUBLIC is shown on public" "$CSV_A" 'any(.[]; .level=="schema" and .database=="orders" and .object=="public" and .grantee=="PUBLIC" and (.privilege|test("USAGE")))'
jqok "schema: pg_catalog and information_schema are left out" "$CSV_A" 'all(.[]; (.schema | IN("pg_catalog","information_schema","pg_toast")) | not)'
if (( MAJOR_A >= 15 )); then
    jqok "PG15+: the public schema is shown as owned by the database owner" "$CSV_A" 'any(.[]; .level=="schema" and .database=="orders" and .object=="public" and .grantee=="app_owner" and .privilege=="OWNER" and (.notes|test("pg_database_owner")))'
fi
conf_with sx schema_exclude='pg_catalog,information_schema,pg_toast,scratch_tmp'
run sx --conf "$T/sx.conf" --server "$SRV_A" --db orders -o "$OUT/sx"; CSV_SX=$(newest sx csv)
jqok "schema_exclude removes the schema and its objects" "$CSV_SX" 'all(.[]; .schema != "scratch_tmp" and .object != "scratch_tmp")'
jqok "schema_exclude: the schema is in the default report" "$CSV_A" 'any(.[]; .schema == "scratch_tmp")'
conf_with si schema_include='report*,public'
run si --conf "$T/si.conf" --server "$SRV_A" --db orders -o "$OUT/si"; CSV_SI=$(newest si csv)
jqok "schema_include report*,public: those schemas only (the pattern is not expanded to file names)" "$CSV_SI" '([.[] | select(.level=="schema") | .object] | unique) == ["public","reporting"]'
jqok "schema_include: nothing from other schemas" "$CSV_SI" 'all(.[]; (.schema | IN("", "public", "reporting")))'

echo "== object level"
jqok "tables: the same privileges on every table are one collapsed row, names in the notes" "$CSV_A" 'any(.[]; .database=="orders" and .object_type=="table" and .schema=="public" and .object=="all tables (3)" and .grantee=="app_rw" and .privilege=="SELECT, INSERT, UPDATE, DELETE" and (.notes|test("customers, order_items, orders")))'
jqok "tables: app_ro SELECT is collapsed too" "$CSV_A" 'any(.[]; .object=="all tables (3)" and .grantee=="app_ro" and .privilege=="SELECT" and .access_path=="direct")'
jqok "tables: a member through a group gets the collapsed row with its chain" "$CSV_A" 'any(.[]; .object=="all tables (3)" and .grantee=="app_user" and .access_path=="app_user → app_rw")'
jqok "tables: privileges that differ between tables are listed table by table" "$CSV_A" 'any(.[]; .object_type=="table" and .object=="orders" and .grantee=="etl_svc" and .privilege=="SELECT, INSERT, UPDATE, DELETE") and any(.[]; .object_type=="table" and .object=="customers" and .grantee=="etl_svc" and .privilege=="SELECT, INSERT, UPDATE") and all(.[]; (.object=="all tables (3)" and .grantee=="etl_svc" and .access_path=="direct") | not)'
jqok "tables: a direct grant for a login role is listed" "$CSV_A" 'any(.[]; .object_type=="table" and .object=="orders" and .grantee=="app_user" and .access_path=="direct" and .privilege=="SELECT")'
jqok "tables: a NOINHERIT member is not effective and needs SET ROLE" "$CSV_A" 'any(.[]; .object=="all tables (3)" and .grantee=="report_user" and .effective=="no" and .needs_set_role=="yes")'
jqok "sequences: collapsed, USAGE, SELECT, UPDATE" "$CSV_A" 'any(.[]; .object_type=="sequence" and .object=="all sequences (3)" and .grantee=="app_rw" and .privilege=="USAGE, SELECT, UPDATE")'
jqok "functions: collapsed for the role that holds EXECUTE on both" "$CSV_A" 'any(.[]; .object_type=="function" and .object=="all functions (2)" and .grantee=="app_rw" and .privilege=="EXECUTE")'
jqok "functions: PUBLIC EXECUTE only on the function that keeps the default" "$CSV_A" '[.[] | select(.level=="object" and .object_type=="function" and .grantee=="PUBLIC" and .database=="orders")] | map(.object) == ["get_customer(integer)"]'
jqok "procedures are listed with their own type" "$CSV_A" 'any(.[]; .object_type=="procedure" and .object=="refresh_reporting()" and .grantee=="etl_svc" and .privilege=="EXECUTE")'
jqok "views and materialized views" "$CSV_A" 'any(.[]; .object_type=="view" and .object=="daily_sales" and .grantee=="app_ro") and any(.[]; .object_type=="matview" and .object=="monthly_sales" and .grantee=="app_ro")'
jqok "types and domains: PUBLIC USAGE collapsed" "$CSV_A" 'any(.[]; .object_type=="type" and .object=="all types (2)" and .grantee=="PUBLIC" and .privilege=="USAGE" and .access_path=="PUBLIC")'
jqok "languages are listed once, collapsed" "$CSV_A" 'any(.[]; .database=="orders" and .object_type=="language" and .grantee=="PUBLIC")'
jqok "column-level grants fill the column field" "$CSV_A" 'any(.[]; .object_type=="column" and .object=="customers" and .column=="ssn" and .grantee=="dba_manideep" and .privilege=="SELECT")'
jqok "column-level grants of another column are separate" "$CSV_A" 'any(.[]; .object_type=="column" and .column=="name" and .grantee=="etl_svc" and .privilege=="UPDATE")'
jqok "row security: policy name, command, enabled" "$CSV_A" 'any(.[]; .object_type=="rls_policy" and .object=="customers" and .grantee=="app_rw" and (.notes|test("policy customers_by_tenant")) and (.notes|test("RLS enabled")) and (.notes|test("not forced")))'
jqok "row security: forced and restrictive" "$CSV_A" 'any(.[]; .object_type=="rls_policy" and .object=="orders" and .grantee=="app_rw" and .privilege=="UPDATE" and (.notes|test("restrictive")) and (.notes|test("forced: the table owner is subject")))'
jqok "row security: a policy for PUBLIC" "$CSV_A" 'any(.[]; .object_type=="rls_policy" and .object=="orders" and .grantee=="PUBLIC" and .privilege=="SELECT" and .access_path=="PUBLIC")'
jqok "row security: members of the policy role are listed with the chain" "$CSV_A" 'any(.[]; .object_type=="rls_policy" and .object=="customers" and .grantee=="app_user" and .access_path=="app_user → app_rw")'
jqok "owners_once: the owner of the objects of a schema once, with a count" "$CSV_A" '[.[] | select(.database=="orders" and .object_type=="owned_objects" and .schema=="public" and .grantee=="app_owner" and .privilege=="OWNER")] | length == 1 and (.[0].object=="all objects owned by app_owner (11)") and (.[0].notes|test("3 tables"))'
jqok "owners_once: no OWNER row on single objects" "$CSV_A" 'all(.[]; (.level=="object" and .privilege=="OWNER" and .object_type != "owned_objects") | not)'
jqok "owners_once: members of the owner role get ALL once per schema" "$CSV_A" 'any(.[]; .object_type=="owned_objects" and .schema=="public" and .grantee=="app_user" and .privilege=="ALL" and .access_path=="app_user → app_rw → app_owner")'
jqok "owners_once: the owner's own grants are not repeated on each object" "$CSV_A" 'all(.[]; (.level=="object" and .grantee=="app_owner" and .object_type != "owned_objects" and .object_type != "language") | not)'
jqok "hostile object names are carried as text" "$CSV_A" 'any(.[]; .object_type=="table" and .object=="<i>t</i>" and .grantee=="app_ro")'
grep -q '"=""=odd"""' "$CSV_A" && ok || bad "a schema name starting with = is protected in the CSV"
grep -q '\\u003ci>t\\u003c/i>' "$HTML_A" && ! grep -q '<i>t</i>' "$HTML_A" && ok || bad "a table name containing HTML is written as \\u003c in the HTML row data (never as markup)"
jqok "billing: its own schema and collapsed tables" "$CSV_A" 'any(.[]; .database=="billing" and .object_type=="table" and .object=="all tables (2)" and .grantee=="billing_rw") and any(.[]; .database=="billing" and .object_type=="table" and .object=="invoice" and .grantee=="billing_ro")'
# shellcheck disable=SC2016  # $nc is a jq variable
jqok "databases not checked have no schema or object rows" "$CSV_A" 'all(.[]; (.database | IN("parked","reporting")) as $nc | ($nc and (.level | IN("schema","object","default","fdw"))) | not)'
# settings that change the object rows
conf_with nocollapse collapse_same_schema=no
run nocollapse --conf "$T/nocollapse.conf" --server "$SRV_A" --db orders -o "$OUT/nocollapse"; CSV_NC=$(newest nocollapse csv)
jqok "collapse_same_schema = no: no collapsed rows" "$CSV_NC" 'all(.[]; (.object | test("^all (tables|views|sequences|functions|types|languages) \\(")) | not)'
jqok "collapse_same_schema = no: app_rw on each of the three tables" "$CSV_NC" '[.[] | select(.level=="object" and .object_type=="table" and .schema=="public" and .grantee=="app_rw" and .access_path=="direct")] | length == 3'
conf_with maxnames collapse_names_max=2
run maxnames --conf "$T/maxnames.conf" --server "$SRV_A" --db orders -o "$OUT/maxnames"; CSV_MN=$(newest maxnames csv)
jqok "collapse_names_max = 2: the notes cut the names" "$CSV_MN" 'any(.[]; .object=="all tables (3)" and (.notes|test("customers, order_items, \\.\\.\\. and 1 more")))'
run c_names0 --conf "$T/maxnames.conf" --check-conf --server "$SRV_A" --db orders; [[ $(rc c_names0) == 0 ]] && ok || bad "collapse_names_max = 2 is valid"
conf_with names0 collapse_names_max=0
run c_names00 --conf "$T/names0.conf" --check-conf; [[ $(rc c_names00) == 2 ]] && ok || bad "collapse_names_max = 0 exits 2"
conf_with oonce owners_once=no
run oo_no --conf "$T/oonce.conf" --server "$SRV_A" --db orders -o "$OUT/oo_no"; CSV_OON=$(newest oo_no csv)
jqok "owners_once = no: no owned_objects summary" "$CSV_OON" 'all(.[]; .object_type != "owned_objects")'
jqok "owners_once = no: the owner's grants on a table are listed" "$CSV_OON" 'any(.[]; .object_type=="table" and .object=="all tables (3)" and .grantee=="app_owner" and (.privilege|test("SELECT")))'

echo "== default privileges"
jqok "default: per creating role, schema and object type" "$CSV_A" 'any(.[]; .level=="default" and .object_type=="table" and .schema=="public" and .object=="(default)" and .grantee=="app_rw" and .privilege=="SELECT, INSERT, UPDATE, DELETE" and (.notes|test("created by app_owner")))'
jqok "default: sequences and another schema" "$CSV_A" 'any(.[]; .level=="default" and .object_type=="sequence" and .grantee=="app_rw") and any(.[]; .level=="default" and .object_type=="table" and .schema=="reporting" and .grantee=="app_ro" and .privilege=="SELECT")'
jqok "default: a global default that revokes the PUBLIC default is shown" "$CSV_A" 'any(.[]; .level=="default" and .object_type=="function" and .schema=="" and .grantee=="PUBLIC" and .privilege=="NONE" and (.notes|test("global default")))'
jqok "default: the creating role is not repeated as a grantee" "$CSV_A" 'all(.[]; (.level=="default" and .grantee=="app_owner") | not)'
jqok "default: members of a grantee group are listed with their chain (what future objects will reach)" "$CSV_A" 'any(.[]; .level=="default" and .grantee=="app_user" and .access_path=="app_user → app_rw" and .effective=="yes")'
jqok "default: a NOINHERIT member of a grantee group is not effective" "$CSV_A" 'any(.[]; .level=="default" and .grantee=="report_user" and .access_path=="report_user → app_ro" and .effective=="no" and .needs_set_role=="yes")'

echo "== foreign data"
jqok "fdw: wrapper USAGE (grantable) and its owner" "$CSV_A" 'any(.[]; .level=="fdw" and .object_type=="foreign_data_wrapper" and .object=="postgres_fdw" and .grantee=="app_owner" and .privilege=="USAGE" and .grantable=="yes") and any(.[]; .object_type=="foreign_data_wrapper" and .object=="postgres_fdw" and .grantee=="postgres" and .privilege=="OWNER")'
jqok "fdw: foreign server with owner, USAGE and options" "$CSV_A" 'any(.[]; .object_type=="foreign_server" and .object=="billing_prd" and .grantee=="app_owner" and .privilege=="OWNER" and (.notes|test("host=billing.internal"))) and any(.[]; .object_type=="foreign_server" and .object=="billing_prd" and .grantee=="app_rw" and .privilege=="USAGE")'
jqok "fdw: the login's own USAGE on the server" "$CSV_A" 'any(.[]; .object_type=="foreign_server" and .object=="billing_prd" and .grantee=="secaudit_ro" and .privilege=="USAGE")'
jqok "fdw: secret-looking wrapper and server options are masked" "$CSV_A" 'any(.[]; .object=="legacy_fdw" and (.notes|test("api_key=\\*{8}"))) and any(.[]; .object=="legacy_srv" and .object_type=="foreign_server" and (.notes|test("sslkey=\\*{8}")) and (.notes|test("type=rest")))'
jqok "fdw: user mapping the login cannot read: hidden" "$CSV_A" 'any(.[]; .object_type=="user_mapping" and .object=="billing_prd" and .grantee=="etl_svc" and .privilege=="USER MAPPING" and (.notes|test("hidden \\(needs owner or superuser\\)")))'
jqok "fdw: a PUBLIC user mapping the login cannot read: hidden" "$CSV_A" 'any(.[]; .object_type=="user_mapping" and .object=="legacy_srv" and .grantee=="PUBLIC" and .access_path=="PUBLIC" and (.notes|test("hidden")))'
jqok "fdw: the login's own mapping shows the remote user and a masked password" "$CSV_A" 'any(.[]; .object_type=="user_mapping" and .grantee=="secaudit_ro" and (.notes|test("remote_user=self_remote")) and (.notes|test("password=\\*{8}")))'
jqok "fdw: foreign table with its server and remote name" "$CSV_A" 'any(.[]; .level=="fdw" and .object_type=="foreign_table" and .schema=="warehouse" and .object=="billing_customers" and .grantee=="etl_svc" and .privilege=="SELECT" and (.notes|test("server billing_prd; remote schema billing, table customers")))'
jqok "fdw: the owner of a foreign table" "$CSV_A" 'any(.[]; .object_type=="foreign_table" and .object=="billing_customers" and .grantee=="app_owner" and .privilege=="OWNER")'
echo "== a superuser reads the user-mapping options; they stay masked"
PGPASSFILE=/nonexistent PGPASSWORD=$PW_A run su --server "$SRV_A" --db orders -u secaudit_super -o "$OUT/su"
[[ $(rc su) == 0 ]] && ok || bad "a superuser login can run the inventory" "rc=$(rc su) $(head -c 300 "$OUT/su.err")"
CSV_SU=$(newest su csv)
jqok "superuser: the remote user of the mapping is shown" "$CSV_SU" 'any(.[]; .object_type=="user_mapping" and .grantee=="etl_svc" and (.notes|test("remote_user=billing_etl"))) and any(.[]; .object_type=="user_mapping" and .grantee=="PUBLIC" and (.notes|test("remote_user=ro_remote")))'
jqok "superuser: the password option is masked" "$CSV_SU" 'any(.[]; .object_type=="user_mapping" and .grantee=="etl_svc" and (.notes|test("password=\\*{8}")))'
for f in "$CSV_SU" "$(newest su html)" "$(newest su txt)" "$OUT/su.out" "$OUT/su.err"; do
    ! grep -q -e '-VALUE' "$f" && ok || bad "superuser run: no secret value in $(basename "$f")"
done
conf_with maskoff mask_patterns=nomatch
PGPASSFILE=/nonexistent PGPASSWORD=$PW_A run maskoff --conf "$T/maskoff.conf" --server "$SRV_A" --db orders -u secaudit_super -o "$OUT/maskoff"
CSV_MO=$(newest maskoff csv)
jqok "mask_patterns is honored: a secret-looking option is shown when no pattern matches" "$CSV_MO" 'any(.[]; .object=="legacy_fdw" and (.notes|test("api_key=wrapper-key-VALUE")))'
jqok "user mapping passwords are masked even when no pattern matches" "$CSV_MO" 'any(.[]; .object_type=="user_mapping" and .grantee=="etl_svc" and (.notes|test("password=\\*{8}")))'
! grep -q -e 'fdw-pw-VALUE' -e 'public-map-pw-VALUE' -e 'self-pw-VALUE' "$CSV_MO" "$(newest maskoff html)" "$(newest maskoff txt)" && ok || bad "a user mapping password never appears, whatever mask_patterns says"

echo "== read-only proof from the server log of A"
LOG_A=$T/server_a.log
mapfile -t STMTS < <(grep -E '^secaudit_ro\|' "$LOG_A" | grep 'statement:' )
[[ ${#STMTS[@]} -gt 0 ]] && ok || bad "the server logged the audit login's statements"
n_ro=$(grep -cE '^secaudit_ro\|.*statement: BEGIN READ ONLY' "$LOG_A"); [[ $n_ro -ge 1 ]] && ok || bad "every session starts BEGIN READ ONLY"
n_wr=$(grep -cE '^secaudit_ro\|.*statement: *(INSERT|UPDATE|DELETE|CREATE|DROP|ALTER|GRANT|REVOKE|TRUNCATE|COPY|VACUUM|ANALYZE|CALL|DO|SET ROLE|RESET ROLE)\b' "$LOG_A" || true)
[[ $n_wr == 0 ]] && ok || bad "the audit login ran no write statement" "$n_wr found"
! grep -q 'cannot execute .* in a read-only transaction' "$LOG_A" && ok || bad "no statement was refused by the read-only transaction (the tool never tries to write)"

echo "== server B on its own port (port $PORT_B, PostgreSQL $VER_B), a different password"
run b --server "$SRV_B" --all-dbs -o "$OUT/b"
[[ $(rc b) == 5 ]] && ok || bad "run on B exits 5" "rc=$(rc b) $(head -c 300 "$OUT/b.err")"
CSV_B=$(newest b csv)
jqok "every CSV row of B names port B" "$CSV_B" "all(.[]; .port == \"=\\\"$PORT_B\\\"\")"
jqok "B shows its own role" "$CSV_B" 'any(.[]; .grantee=="role_only_on_b")'
if (( MAJOR_B >= 15 )); then jqok "B (PG$MAJOR_B) lists parameter grants" "$CSV_B" 'any(.[]; .object_type=="parameter" and .grantee=="etl_svc")'; fi
jqok "B shows nothing from A" "$CSV_B" 'all(.[]; .grantee != "role_only_on_a")'
grep -q "127.0.0.1:$PORT_B" "$(newest b html)" && ok || bad "B's HTML shows host:port"
echo "== the port decides the password"
printf '127.0.0.1:%s:*:secaudit_ro:%s\n' "$PORT_A" "$PW_A" >"$T/pgpass_only_a"; chmod 600 "$T/pgpass_only_a"
PGPASSFILE=$T/pgpass_only_a run wrongpw --server "$SRV_B" --db orders -o "$OUT/wrongpw"
[[ $(rc wrongpw) -ge 3 ]] && ok || bad "B with only A's password in .pgpass fails (not 0/1/2)" "rc=$(rc wrongpw)"
[[ -z "$(ls "$OUT/wrongpw" 2>/dev/null)" ]] && ok || bad "a failed run writes no report"
! grep -q -e "$PW_A" -e "$PW_B" "$OUT/wrongpw.err" "$OUT/wrongpw.out" && ok || bad "a failed login prints no password"
PGPASSFILE=/nonexistent PGPASSWORD=$PW_B run envpw --server "$SRV_B" --db orders -o "$OUT/envpw"
[[ $(rc envpw) == 0 ]] && ok || bad "PGPASSWORD works without a .pgpass" "rc=$(rc envpw) $(head -c 300 "$OUT/envpw.err")"
echo "== IAM token with the port of the server (a stub aws command)"
mkdir -p "$WORK/bin"
cat >"$WORK/bin/aws" <<STUB
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$T/aws.args"
printf '%s' "$PW_B"
STUB
chmod +x "$WORK/bin/aws"
conf_with iam auth=iam sslmode=require
PATH=$WORK/bin:$PATH PGPASSFILE=/nonexistent run iam --conf "$T/iam.conf" --server "$SRV_B" --db orders --aws-region eu-west-1 -o "$OUT/iam"
[[ $(rc iam) == 0 ]] && ok || bad "auth = iam works with a token from aws" "rc=$(rc iam) $(head -c 300 "$OUT/iam.err")"
grep -q -e "--port $PORT_B" "$T/aws.args" 2>/dev/null && ok || bad "the IAM token is requested for the server's port" "$(cat "$T/aws.args" 2>/dev/null)"
grep -q -e '--hostname 127.0.0.1' -e '--username secaudit_ro' -e '--region eu-west-1' "$T/aws.args" 2>/dev/null && ok || bad "the IAM token call has host, user and region"
! grep -q "$PW_B" "$OUT/iam.err" "$OUT/iam.out" && ok || bad "the IAM token is not printed"

echo "== Windows Git Bash: jq.exe and psql.exe end every line with CR+LF (stand-in programs on the PATH)"
# The shims call the real jq / psql and add a CR before every line feed. Modes, set per run in CRLF_JQ / CRLF_PSQL:
#   CRLF_JQ=names  only the database list (jq -r '.[]') gets CRs: the exact failure seen on Windows ("no check result")
#   CRLF_JQ=all    every jq output gets CRs;  CRLF_PSQL=1  psql output and psql errors get CRs
#   CRLF_JQ=break  the database list comes back with an X added to every name (proves the error message names the database)
mkdir -p "$WORK/crlf"
REAL_JQ=$(command -v jq); REAL_PSQL=$(command -v psql)
cat >"$WORK/crlf/jq" <<SHIM
#!/usr/bin/env bash
case "\${CRLF_JQ:-}:\$*" in
    all:*|names:"-r .[]") "$REAL_JQ" "\$@" | sed 's/\$/\r/'; exit "\${PIPESTATUS[0]}" ;;
    break:"-r .[]")       "$REAL_JQ" "\$@" | sed 's/\$/X/'; exit "\${PIPESTATUS[0]}" ;;
esac
exec "$REAL_JQ" "\$@"
SHIM
cat >"$WORK/crlf/psql" <<SHIM
#!/usr/bin/env bash
[[ -n "\${CRLF_PSQL:-}" ]] || exec "$REAL_PSQL" "\$@"
err="$WORK/crlf/psql.err.\$\$"
"$REAL_PSQL" "\$@" 2>"\$err" | sed 's/\$/\r/'; rc=\${PIPESTATUS[0]}
sed 's/\$/\r/' "\$err" >&2
exit "\$rc"
SHIM
chmod +x "$WORK/crlf/jq" "$WORK/crlf/psql"
# comparable(FILE): the CSV rows without the time of collection, sorted
comparable() { csvj "$1" | jq -c 'map(del(.collected_at)) | sort_by(.level, .database, .object_type, .object, .grantee, .privilege, .access_path)'; }
run crlf_base --server "$SRV_A" --all-dbs -o "$OUT/crlf_base"
CRLF_BASE=$(comparable "$(newest crlf_base csv)")
CRLF_JQ=names PATH=$WORK/crlf:$PATH run crlf_names --server "$SRV_A" --all-dbs -o "$OUT/crlf_names"
[[ $(rc crlf_names) == 5 ]] && ! grep -q 'internal check failed' "$OUT/crlf_names.err" && ok || bad "CR after every database name (names only): same exit code as without, no 'internal check failed'" "rc=$(rc crlf_names) $(grep -m1 'internal check' "$OUT/crlf_names.err")"
[[ "$(comparable "$(newest crlf_names csv)")" == "$CRLF_BASE" ]] && ok || bad "CR after every database name: the rows are the same as without"
CRLF_JQ=all CRLF_PSQL=1 PG_PERMS_STRIP_CR=1 PATH=$WORK/crlf:$PATH run crlf_all --server "$SRV_A" --all-dbs -o "$OUT/crlf_all"
[[ $(rc crlf_all) == 5 ]] && ok || bad "CR+LF from every jq and psql output: same exit code as without" "rc=$(rc crlf_all) $(head -c 300 "$OUT/crlf_all.err")"
[[ "$(comparable "$(newest crlf_all csv)")" == "$CRLF_BASE" ]] && ok || bad "CR+LF from jq and psql: the CSV rows are the same as without"
for f in "$(newest crlf_all csv)" "$(newest crlf_all html)" "$(newest crlf_all txt)" "$OUT/crlf_all.out" "$OUT/crlf_all.err"; do
    ! grep -q $'\r' "$f" && ok || bad "CR+LF from jq and psql: no CR reaches ${f##*/}"
done
diff <(sed '/^Generated:/d' "$(newest crlf_base txt)") <(sed '/^Generated:/d' "$(newest crlf_all txt)") >/dev/null && ok || bad "CR+LF from jq and psql: the text report equals the one without"
CRLF_JQ=all CRLF_PSQL=1 PATH=$WORK/crlf:$PATH run crlf_nostrip --server "$SRV_A" --all-dbs -o "$OUT/crlf_nostrip"
[[ $(rc crlf_nostrip) == 5 ]] && ok || bad "CR+LF on a platform not recognised as Windows (no PG_PERMS_STRIP_CR): the script notices the CR from jq and strips it" "rc=$(rc crlf_nostrip) $(tail -n 2 "$OUT/crlf_nostrip.err" | head -c 400)"
CRLF_JQ=break PATH=$WORK/crlf:$PATH run crlf_break --server "$SRV_A" --all-dbs -o "$OUT/crlf_break"
[[ $(rc crlf_break) == 3 ]] && grep -q 'no check result for database(s) "billing"' "$OUT/crlf_break.err" && grep -q 'billingX' "$OUT/crlf_break.err" && ok || bad "a database without a check result is named in the error, with the names the run saw" "$(grep -m1 'internal check' "$OUT/crlf_break.err" | head -c 300)"
sed 's/$/\r/' "$CONF" >"$T/crlf.conf"
run crlf_conf --conf "$T/crlf.conf" --check-conf; [[ $(rc crlf_conf) == 0 ]] && ok || bad "a settings file saved with CR+LF line ends is read" "$(head -c 200 "$OUT/crlf_conf.err")"
printf '%s\r\n%s\r\n' "$SRV_A" "$SRV_B" >"$T/crlf_servers.txt"
run crlf_servers --servers-file "$T/crlf_servers.txt" --check-conf; [[ $(rc crlf_servers) == 0 ]] && grep -q "127.0.0.1:$PORT_B" "$OUT/crlf_servers.out" && ok || bad "a servers file saved with CR+LF line ends is read" "$(head -c 200 "$OUT/crlf_servers.err")"
# the repository must hand out LF line ends on Windows too (git autocrlf would add CR to a script, and bash cannot run that)
[[ -f "$ROOT/.gitattributes" ]] && grep -q 'eol=lf' "$ROOT/.gitattributes" && ok || bad ".gitattributes keeps the scripts and libraries at LF line ends"
LF_FILES=("$ROOT/pg_perms_inventory.sh" "$ROOT/pg_perms_inventory.conf" "$ROOT"/lib/* "$ROOT"/tests/*.sh "$ROOT"/tests/*.sql)
! grep -lI $'\r' "${LF_FILES[@]}" >/dev/null 2>&1 && ok || bad "no script, library, settings or SQL file contains a CR"

echo "== one database, and a plain login"
run one --server "$SRV_A" --db orders -o "$OUT/one"
[[ $(rc one) == 0 ]] && ok || bad "--db orders exits 0" "rc=$(rc one) $(head -c 300 "$OUT/one.err")"
CSV_ONE=$(newest one csv)
jqok "--db keeps the server-level rows and one database" "$CSV_ONE" '(map(select(.level=="database") | .database) | unique) == ["orders"] and any(.[]; .level=="server")'
run notchk --server "$SRV_A" --db reporting -o "$OUT/notchk"
[[ $(rc notchk) == 5 ]] && ok || bad "--db reporting (no CONNECT) exits 5" "rc=$(rc notchk)"
run parked --server "$SRV_A" --db parked -o "$OUT/parked"
[[ $(rc parked) == 5 ]] && grep -q 'datallowconn' "$(newest parked txt)" && ok || bad "--db parked: not checked because connections are off"
# a plain login (member of nothing) must give the same rows as the audit login (user mappings differ: each login sees only its own options)
PGPASSFILE=/nonexistent PGPASSWORD=x run plain --server "$SRV_A" --db orders -u app_user -o "$OUT/plain"
[[ $(rc plain) == 0 ]] && ok || bad "a plain login can run the inventory" "rc=$(rc plain) $(head -c 300 "$OUT/plain.err")"
strip() { csvj "$1" | jq -c 'map(select(.object_type != "user_mapping") | del(.collected_at)) | sort_by(.level, .database, .object_type, .object, .grantee, .privilege, .access_path)'; }
[[ "$(strip "$CSV_ONE")" == "$(strip "$(newest plain csv)")" ]] && ok || bad "a plain login sees the same privileges as the audit login (pg_read_all_settings is not needed in this release)"

echo "== settings that change the report"
conf_with noonce owners_once=no
run noonce --conf "$T/noonce.conf" --server "$SRV_A" --db orders -o "$OUT/noonce"; CSV_N=$(newest noonce csv)
jqok "owners_once = no: no ALL summary rows" "$CSV_N" 'all(.[]; (.privilege == "ALL" and .object_type != "rls_policy") | not)'
jqok "owners_once = no: the owner's own grants are listed" "$CSV_N" 'any(.[]; .database=="orders" and .grantee=="app_owner" and .privilege=="CONNECT, CREATE, TEMP")'
conf_with roles role_include='app_*,billing_*' role_exclude='app_ro,*_owner'
run roles --conf "$T/roles.conf" --server "$SRV_A" --db orders -o "$OUT/roles"; CSV_R=$(newest roles csv)
jqok "role_include / role_exclude: only matching roles are grantees" "$CSV_R" 'all(.[]; .grantee | IN("PUBLIC") or test("^(app_|billing_)")) and all(.[]; .grantee != "app_ro" and (.grantee|test("_owner$")|not))'
run fmt --server "$SRV_A" --db orders --formats csv -o "$OUT/fmt"
[[ $(ls "$OUT/fmt" | wc -l) == 1 && -n "$(newest fmt csv)" ]] && grep -q 'Output (1 files)\|Output (1 file)' "$OUT/fmt.out" && ok || bad "--formats csv writes only the CSV"
run fmt2 --server "$SRV_A" --db orders --formats html,txt -o "$OUT/fmt2"
[[ $(ls "$OUT/fmt2" | wc -l) == 2 && -z "$(newest fmt2 csv)" ]] && ok || bad "--formats html,txt writes two files"
conf_with tmo statement_timeout=1ms
run timeout --conf "$T/tmo.conf" --server "$SRV_A" --db orders -o "$OUT/timeout"
[[ $(rc timeout) -ge 3 ]] && ok || bad "a 1 ms statement_timeout stops the run" "rc=$(rc timeout)"
run relative --server "$SRV_A" --db orders --formats csv -o ./rel_reports
[[ -d "$WORK/rel_reports" ]] && ok || bad "a relative output folder is created where the script is run"
case "$(cat "$OUT/relative.out")" in *"  $WORK/rel_reports/"*|*"  /"*"rel_reports/"*) ok ;; *) bad "even for a relative output folder the printed path is full" ;; esac

echo "== effective access: chains, NOINHERIT, predefined roles"
jqok "chain_a -> chain_b -> chain_c: the last hop does not inherit, so SELECT is not effective, only after SET ROLE" "$CSV_A" 'any(.[]; .database=="orders" and .object=="orders" and .grantee=="chain_a" and .access_path=="chain_a → chain_b → chain_c" and .effective=="no" and .needs_set_role=="yes")'
jqok "chain_b -> chain_c: a NOINHERIT group does not inherit its own group" "$CSV_A" 'any(.[]; .database=="orders" and .object=="orders" and .grantee=="chain_b" and .access_path=="chain_b → chain_c" and .effective=="no")'
jqok "chain_c holds the SELECT directly and effectively" "$CSV_A" 'any(.[]; .database=="orders" and .object=="orders" and .grantee=="chain_c" and .access_path=="direct" and .effective=="yes" and .needs_set_role=="no")'
jqok "a three-hop chain with inheriting hops is shown as app_user -> app_rw -> app_owner" "$CSV_A" 'any(.[]; .database=="orders" and .grantee=="app_user" and .access_path=="app_user → app_rw → app_owner" and .effective=="yes")'
jqok "a NOINHERIT login (report_user) holds the group privileges only after SET ROLE" "$CSV_A" 'any(.[]; .database=="orders" and .object_type=="schema" and .grantee=="report_user" and .access_path=="report_user → app_ro" and .effective=="no" and .needs_set_role=="yes")'
jqok "predefined: a direct member of pg_write_all_data holds INSERT, UPDATE, DELETE, USAGE effectively in every checked database" "$CSV_A" '[.[] | select(.object_type=="predefined_role" and .object=="pg_write_all_data" and .grantee=="etl_svc" and .access_path=="etl_svc → pg_write_all_data" and .effective=="yes" and .privilege=="USAGE, INSERT, UPDATE, DELETE") | .database] | sort == ["billing","orders","postgres"]'
jqok "predefined: through a group (app_ro -> pg_read_all_data) the group and its inheriting members hold SELECT, USAGE" "$CSV_A" 'any(.[]; .database=="orders" and .object_type=="predefined_role" and .grantee=="app_ro" and .access_path=="app_ro → pg_read_all_data" and .effective=="yes" and .privilege=="USAGE, SELECT") and any(.[]; .database=="orders" and .object_type=="predefined_role" and .grantee=="report_user" and .access_path=="report_user → app_ro → pg_read_all_data" and .effective=="no" and .needs_set_role=="yes")'
if (( MAJOR_A >= 16 )); then
    jqok "predefined, PG16: etl_svc holds app_ro without INHERIT, so pg_read_all_data is not effective for it" "$CSV_A" 'any(.[]; .database=="orders" and .object_type=="predefined_role" and .grantee=="etl_svc" and .access_path=="etl_svc → app_ro → pg_read_all_data" and .effective=="no")'
else
    jqok "predefined, before PG16: etl_svc has INHERIT, so pg_read_all_data is effective for it" "$CSV_A" 'any(.[]; .database=="orders" and .object_type=="predefined_role" and .grantee=="etl_svc" and .access_path=="etl_svc → app_ro → pg_read_all_data" and .effective=="yes")'
fi
jqok "predefined: databases that are not checked get no predefined-role rows" "$CSV_A" 'all(.[]; (.object_type=="predefined_role" and (.database=="parked" or .database=="reporting")) | not)'

echo "== --role"
run role_u --server "$SRV_A" --db orders --role app_user -o "$OUT/role_u"
[[ $(rc role_u) == 0 ]] && ok || bad "--role app_user exits 0" "rc=$(rc role_u) $(head -c 300 "$OUT/role_u.err")"
CSV_RU=$(newest role_u csv)
jqok "--role: every row is the role's own (own and inherited rows, no other grantee, no PUBLIC)" "$CSV_RU" 'length > 5 and all(.[]; .grantee=="app_user")'
jqok "--role: all levels are there (server, database, schema, object)" "$CSV_RU" '[.[].level] | unique | (index("server") != null and index("database") != null and index("schema") != null and index("object") != null)'
jqok "--role: inherited rows with their chain" "$CSV_RU" 'any(.[]; .access_path=="app_user → app_rw → app_owner") and any(.[]; .access_path=="app_user → app_rw")'
printed_paths role_u | grep -q 'role-app_user' && ok || bad "--role: the file names say which role" "$(printed_paths role_u | head -n1)"
grep -q 'View: *role app_user only' "$(newest role_u txt)" && ok || bad "--role: the text report says which view it is"
grep -q 'View: role app_user only' "$(newest role_u html)" && ok || bad "--role: the HTML report says which view it is"
run role_up --server "$SRV_A" --db orders --role app_user --with-public -o "$OUT/role_up"
jqok "--with-public adds the PUBLIC rows" "$(newest role_up csv)" 'any(.[]; .grantee=="PUBLIC") and all(.[]; .grantee=="app_user" or .grantee=="PUBLIC")'
run role_none --server "$SRV_A" --db orders --role no_such_role -o "$OUT/role_none"
[[ $(rc role_none) == 1 ]] && grep -q 'role no_such_role does not exist' "$OUT/role_none.err" && [[ ! -e "$OUT/role_none" ]] && ok || bad "an unknown role exits 1, says so, writes nothing" "rc=$(rc role_none) $(head -c 200 "$OUT/role_none.err")"
run role_hidden --server "$SRV_A" --db orders --role rds_decoy -o "$OUT/role_hidden"
[[ $(rc role_hidden) == 1 ]] && grep -q 'hidden by role_include / role_exclude' "$OUT/role_hidden.err" && ok || bad "a role hidden by role_exclude exits 1 with the reason" "rc=$(rc role_hidden) $(head -c 200 "$OUT/role_hidden.err")"
run role_glob --server "$SRV_A" --db orders --role '*' -o "$OUT/role_glob"
[[ $(rc role_glob) == 1 ]] && ok || bad "--role '*' is a role name, not a pattern (exits 1)"
run role_pub --server "$SRV_A" --db orders --with-public -o "$OUT/role_pub"
[[ $(rc role_pub) == 1 ]] && ok || bad "--with-public without --role exits 1"
run role_noinh --server "$SRV_A" --db orders --role report_user -o "$OUT/role_noinh"
jqok "--role report_user (NOINHERIT): its group privileges are not effective, SET ROLE needed" "$(newest role_noinh csv)" 'any(.[]; .access_path=="report_user → app_ro" and .effective=="no" and .needs_set_role=="yes") and all(.[]; .access_path=="report_user → app_ro" and .effective=="no" or .access_path != "report_user → app_ro")'

echo "== --object"
run obj_t --server "$SRV_A" --object orders.public.orders -o "$OUT/obj_t"
[[ $(rc obj_t) == 0 ]] && ok || bad "--object DB.SCHEMA.OBJECT exits 0 without --db" "rc=$(rc obj_t) $(head -c 300 "$OUT/obj_t.err")"
CSV_OT=$(newest obj_t csv)
mapfile -t PRINTED_OT < <(printed_paths obj_t)
[[ ${#PRINTED_OT[@]} == 3 && "${PRINTED_OT[0]}" == /* && "${PRINTED_OT[0]}" == *object-orders-public-orders* ]] && ok || bad "--object writes csv, html and txt with full paths, named after the object" "${PRINTED_OT[*]}"
jqok "--object: only that database and no server-level rows" "$CSV_OT" 'all(.[]; .database=="orders" and .level != "server")'
jqok "--object: the object's own rows only (no other table, no collapsed rows)" "$CSV_OT" 'all(.[]; (.level != "object") or .object=="orders")'
jqok "--object: the owner, once" "$CSV_OT" '[.[] | select(.level=="object" and .object_type=="table" and .privilege=="OWNER")] | length == 1 and .[0].grantee=="app_owner"'
jqok "--object: members of the owner reach it as ALL through the chain" "$CSV_OT" 'any(.[]; .level=="object" and .grantee=="app_user" and .privilege=="ALL" and .access_path=="app_user → app_rw → app_owner")'
jqok "--object: direct grants, inherited grants and a NOINHERIT path" "$CSV_OT" 'any(.[]; .level=="object" and .grantee=="app_rw" and .access_path=="direct") and any(.[]; .level=="object" and .grantee=="app_user" and .access_path=="app_user → app_rw" and .effective=="yes") and any(.[]; .level=="object" and .grantee=="chain_a" and .effective=="no")'
jqok "--object: the superuser and rds_superuser members, noted at database level" "$CSV_OT" 'any(.[]; .level=="database" and .grantee=="postgres" and .privilege=="ALL") and any(.[]; .level=="database" and .grantee=="dba_manideep" and .access_path=="dba_manideep → rds_superuser")'
jqok "--object: PUBLIC is shown (CONNECT, schema USAGE, the RLS policy)" "$CSV_OT" 'any(.[]; .level=="database" and .grantee=="PUBLIC" and .privilege=="CONNECT") and any(.[]; .level=="schema" and .grantee=="PUBLIC") and any(.[]; .object_type=="rls_policy" and .grantee=="PUBLIC")'
jqok "--object: predefined roles that reach it" "$CSV_OT" 'any(.[]; .object_type=="predefined_role" and .grantee=="etl_svc" and .object=="pg_write_all_data")'
jqok "--object: RLS policies are noted" "$CSV_OT" 'any(.[]; .object_type=="rls_policy" and (.notes|test("policy orders_no_zero")))'
run obj_c --server "$SRV_A" --object public.customers --db orders -o "$OUT/obj_c"
jqok "--object: column-level grants of the table are included, with the column" "$(newest obj_c csv)" 'any(.[]; .object_type=="column" and .column=="ssn" and .grantee=="dba_manideep") and any(.[]; .object_type=="column" and .column=="name" and .grantee=="etl_svc")'
run obj_f --server "$SRV_A" --object public.get_order --db orders -o "$OUT/obj_f"
jqok "--object: a function is found by its name, without the argument list" "$(newest obj_f csv)" 'any(.[]; .object_type=="function" and (.object|startswith("get_order(")))  and all(.[]; .object_type != "function" or (.object|startswith("get_order(")))'
run obj_s --server "$SRV_A" --object reporting --db orders -o "$OUT/obj_s"
jqok "--object SCHEMA: the schema rows (and the way in), no object rows" "$(newest obj_s csv)" 'any(.[]; .level=="schema" and .schema=="reporting" and .grantee=="app_rw") and all(.[]; .level != "object")'
run obj_q --server "$SRV_A" --object '"=odd".<i>t</i>' --db orders -o "$OUT/obj_q"
[[ $(rc obj_q) == 0 ]] && jqok "--object: a quoted schema name and a hostile object name" "$(newest obj_q csv)" 'any(.[]; .object=="<i>t</i>" and (.schema|test("odd")) and .grantee=="app_ro")' || bad "--object with a quoted schema exits 0" "rc=$(rc obj_q) $(head -c 200 "$OUT/obj_q.err")"
run obj_ft --server "$SRV_A" --object warehouse.billing_customers --db orders -o "$OUT/obj_ft"
if [[ -n "$(newest obj_ft csv)" ]]; then jqok "--object: a foreign table is found (its owner and grants)" "$(newest obj_ft csv)" 'any(.[]; .object_type=="foreign_table" and .grantee=="etl_svc")'; else ok; fi
run obj_all --server "$SRV_A" --object invoices.invoice --all-dbs -o "$OUT/obj_all"
[[ $(rc obj_all) == 5 ]] && ok || bad "--object with --all-dbs: rows only where it exists, exit 5 for the databases not checked" "rc=$(rc obj_all) $(head -c 200 "$OUT/obj_all.err")"
jqok "--object with --all-dbs: only the database that has the object" "$(newest obj_all csv)" 'length > 0 and all(.[]; .database=="billing")'
run obj_r --server "$SRV_A" --object orders.public.orders --role app_user -o "$OUT/obj_r"
jqok "--object with --role: one role's access to one object" "$(newest obj_r csv)" 'length > 3 and all(.[]; .grantee=="app_user" and .database=="orders")'
for spec in nosuch public.nosuch_table orders.nosuch.orders nodb.public.orders pg_catalog.pg_class a.b.c.d '.x' 'x.' '"x.y'; do
    n=obj_err_${spec//[^A-Za-z0-9]/_}
    run "$n" --server "$SRV_A" --db orders --object "$spec" -o "$OUT/$n"
    [[ $(rc "$n") == 1 && ! -e "$OUT/$n" && -s "$OUT/$n.err" ]] && ok || bad "--object '$spec' exits 1 with a message and writes nothing" "rc=$(rc "$n") $(head -c 200 "$OUT/$n.err")"
done
grep -q 'schema_exclude' "$OUT/obj_err_pg_catalog_pg_class.err" && ok || bad "an object in an excluded schema says that schema_exclude hides it"
grep -q 'public.nosuch_table\|nosuch_table' "$OUT/obj_err_public_nosuch_table.err" && ok || bad "an unknown object is named in the message"
run obj_nodb --server "$SRV_A" --object public.orders -o "$OUT/obj_nodb"
[[ $(rc obj_nodb) == 1 ]] && ok || bad "--object SCHEMA.OBJECT without --db / --all-dbs exits 1"
run obj_glob --server "$SRV_A" --db orders --object 'public.*' -o "$OUT/obj_glob"
[[ $(rc obj_glob) == 1 ]] && ok || bad "--object public.* is a name, not a pattern (exits 1, no expansion)"
run obj_nc --server "$SRV_A" --object parked.public.x -o "$OUT/obj_nc"
[[ $(rc obj_nc) == 1 ]] && grep -q 'could not be checked' "$OUT/obj_nc.err" && ok || bad "an object in a database that cannot be checked exits 1 with the reason" "rc=$(rc obj_nc) $(head -c 200 "$OUT/obj_nc.err")"

echo "== several servers (servers_file), combined report, unreachable server, exit codes 5 / 6"
printf '# the two test servers\n%s   # A\n\n  %s\n' "$SRV_A" "$SRV_B" >"$T/servers_ok.txt"
printf '%s\n127.0.0.1:1   # nothing listens here\n%s\n' "$SRV_A" "$SRV_B" >"$T/servers_down.txt"
printf '127.0.0.1:1\n127.0.0.1:2\n' >"$T/servers_alldown.txt"
run m_ok --servers-file "$T/servers_ok.txt" --db orders -o "$OUT/m_ok"
[[ $(rc m_ok) == 0 ]] && ok || bad "two servers from a servers file exit 0" "rc=$(rc m_ok) $(tail -c 300 "$OUT/m_ok.err")"
mapfile -t PM < <(printed_paths m_ok)
[[ ${#PM[@]} == 9 ]] && ok || bad "6 per-server files and 3 combined files are printed" "${#PM[@]}: ${PM[*]}"
allabs=1; for f in "${PM[@]}"; do [[ "$f" == /* && -s "$f" ]] || allabs=0; done
[[ $allabs == 1 ]] && ok || bad "every printed path is full and exists"
CSV_MC=$(ls "$OUT"/m_ok/pg_perms_combined_*.csv 2>/dev/null | head -n1); TXT_MC=$(ls "$OUT"/m_ok/pg_perms_combined_*.txt 2>/dev/null | head -n1); HTML_MC=$(ls "$OUT"/m_ok/pg_perms_combined_*.html 2>/dev/null | head -n1)
jqok "combined CSV: rows of both servers, told apart by the server and port columns" "$CSV_MC" '([.[] | .port | gsub("[^0-9]"; "")] | unique) == ["'"$PORT_A"'","'"$PORT_B"'"] and all(.[]; .server | test("127.0.0.1"))'
jqok "combined CSV: the other server's own role is there once per server" "$CSV_MC" '[.[] | select(.grantee=="role_only_on_a")] | length > 0' 
jqok "combined CSV: role_only_on_b only from port $PORT_B" "$CSV_MC" 'all(.[]; .grantee != "role_only_on_b" or (.port | test("'"$PORT_B"'")))'
n_a=$(csvj "$(ls "$OUT"/m_ok/pg_perms_127-0-0-1-"$PORT_A"_*.csv)" | jq length); n_b=$(csvj "$(ls "$OUT"/m_ok/pg_perms_127-0-0-1-"$PORT_B"_*.csv)" | jq length); n_c=$(csvj "$CSV_MC" | jq length)
[[ $n_c == $((n_a + n_b)) ]] && ok || bad "the combined CSV holds every row of the per-server CSVs" "$n_a + $n_b != $n_c"
grep -q '^Servers$' "$TXT_MC" && grep -q "127.0.0.1:$PORT_A  *ok" "$TXT_MC" && grep -q "127.0.0.1:$PORT_B  *ok" "$TXT_MC" && ok || bad "the combined text report has a Servers section with both servers ok"
grep -q "== 127.0.0.1:$PORT_A orders " "$TXT_MC" && grep -q "== 127.0.0.1:$PORT_B orders " "$TXT_MC" && ok || bad "the combined text report keeps the servers apart (server in front of the database)"
grep -q 'id="servers"' "$HTML_MC" && ok || bad "the combined HTML has a Servers table"
[[ "$(head -c 3 "$CSV_MC" | od -An -tx1 | tr -d ' \n')" == efbbbf ]] && ok || bad "the combined CSV has the Excel BOM and no banner line"
sed -n 1p "$CSV_MC" | grep -q '"server","port","database"' && ok || bad "the combined CSV starts with the header line"
conf_with m_conf servers_file="$T/servers_ok.txt"
run m_one --conf "$T/m_conf.conf" --server "$SRV_A" --db orders -o "$OUT/m_one"
[[ $(rc m_one) == 0 && $(ls "$OUT/m_one" | wc -l) == 3 && -z "$(ls "$OUT"/m_one/*combined* 2>/dev/null)" ]] && ok || bad "--server wins over the servers_file setting (one server, no combined report)" "rc=$(rc m_one)"
run m_conf --conf "$T/m_conf.conf" --db orders -o "$OUT/m_conf"
[[ $(rc m_conf) == 0 && -n "$(ls "$OUT"/m_conf/*combined*.csv 2>/dev/null)" ]] && ok || bad "the servers_file setting alone runs several servers" "rc=$(rc m_conf)"
run m_port --servers-file "$T/servers_ok.txt" --port 5999 --db orders -o "$OUT/m_port"
[[ $(rc m_port) == 0 ]] && ok || bad "--port does not clash with HOST:PORT lines of a servers file" "rc=$(rc m_port) $(tail -c 200 "$OUT/m_port.err")"
run m_down --servers-file "$T/servers_down.txt" --db orders -o "$OUT/m_down"
[[ $(rc m_down) == 6 ]] && ok || bad "an unreachable server: exit 6" "rc=$(rc m_down) $(tail -c 300 "$OUT/m_down.err")"
TXT_MD=$(ls "$OUT"/m_down/pg_perms_combined_*.txt 2>/dev/null | head -n1); CSV_MD=$(ls "$OUT"/m_down/pg_perms_combined_*.csv 2>/dev/null | head -n1)
grep -q '127.0.0.1:1  *UNREACHABLE' "$TXT_MD" && ok || bad "the unreachable server is marked in the combined text report"
grep -q 'UNREACHABLE' "$(ls "$OUT"/m_down/pg_perms_combined_*.html | head -n1)" && ok || bad "the unreachable server is marked in the combined HTML"
[[ $(ls "$OUT"/m_down/pg_perms_127-0-0-1-*.csv | wc -l) == 2 ]] && ok || bad "the reachable servers still get their own reports"
jqok "unreachable server: the others' rows are in the combined CSV" "$CSV_MD" '([.[] | .port | gsub("[^0-9]"; "")] | unique) == ["'"$PORT_A"'","'"$PORT_B"'"]'
grep -q 'could not be read' "$OUT/m_down.err" && grep -q '127.0.0.1:1' "$OUT/m_down.err" && ok || bad "the warning names the server that could not be read"
run m_alldown --servers-file "$T/servers_alldown.txt" --db orders -o "$OUT/m_alldown"
[[ $(rc m_alldown) == 6 && -n "$(ls "$OUT"/m_alldown/pg_perms_combined_*.txt 2>/dev/null)" ]] && ok || bad "all servers unreachable: exit 6, combined report still written" "rc=$(rc m_alldown)"
run m_nc --servers-file "$T/servers_ok.txt" --all-dbs -o "$OUT/m_nc"
[[ $(rc m_nc) == 5 ]] && ok || bad "several servers, databases not checked: exit 5" "rc=$(rc m_nc)"
run m_nc6 --servers-file "$T/servers_down.txt" --all-dbs -o "$OUT/m_nc6"
[[ $(rc m_nc6) == 6 ]] && ok || bad "exit 6 wins over exit 5" "rc=$(rc m_nc6)"
run m_obj --servers-file "$T/servers_ok.txt" --object orders.public.orders -o "$OUT/m_obj"
[[ $(rc m_obj) == 0 ]] && jqok "--object over several servers: the object on both" "$(ls "$OUT"/m_obj/pg_perms_combined_*.csv | head -n1)" '([.[] | .port] | unique | length) == 2 and all(.[]; .level != "server")' || bad "--object over a servers file exits 0" "rc=$(rc m_obj) $(tail -c 200 "$OUT/m_obj.err")"
run m_role --servers-file "$T/servers_ok.txt" --role role_only_on_a --db orders -o "$OUT/m_role"
[[ $(rc m_role) == 6 ]] && grep -q 'role_only_on_a only' "$(ls "$OUT"/m_role/pg_perms_combined_*.txt | head -n1)" && grep -qi 'FAILED' "$(ls "$OUT"/m_role/pg_perms_combined_*.txt | head -n1)" && ok || bad "a role that exists on one server only: that server is read, the other is marked failed, exit 6" "rc=$(rc m_role)"
printf 'host one\n' >"$T/servers_space.txt"; printf '127.0.0.1:abc\n' >"$T/servers_badport.txt"; printf '%s\n%s\n' "$SRV_A" "$SRV_A" >"$T/servers_dup.txt"; printf '# nothing\n\n' >"$T/servers_empty.txt"
for f in space badport dup empty; do
    run "m_bad_$f" --servers-file "$T/servers_$f.txt" --db orders -o "$OUT/m_bad_$f"
    [[ $(rc "m_bad_$f") == 2 && ! -e "$OUT/m_bad_$f" ]] && ok || bad "a bad servers file ($f) exits 2 and writes nothing" "rc=$(rc "m_bad_$f") $(head -c 200 "$OUT/m_bad_$f.err")"
done
run m_missing --servers-file "$T/no_such_servers.txt" --db orders; [[ $(rc m_missing) == 2 ]] && ok || bad "a missing servers file exits 2"
run m_both --servers-file "$T/servers_ok.txt" --server "$SRV_A" --db orders; [[ $(rc m_both) == 1 ]] && ok || bad "--server with --servers-file exits 1"
run m_chk --servers-file "$T/servers_ok.txt" --check-conf
[[ $(rc m_chk) == 0 ]] && grep -q "Servers (2, from $T/servers_ok.txt): $SRV_A $SRV_B" "$OUT/m_chk.out" && ok || bad "--check-conf lists the servers of the file" "$(tail -n 3 "$OUT/m_chk.out")"

echo "== e-mail (fake sendmail / mailx, no mail leaves the box), exit 7"
MAILBIN=$T/mailbin; MAILCAP=$T/mailcap; mkdir -p "$MAILBIN" "$MAILCAP"
printf '#!/bin/sh\ncat >"%s/sendmail.msg"\necho "$*" >"%s/sendmail.args"\n' "$MAILCAP" "$MAILCAP" >"$MAILBIN/sendmail"
printf '#!/bin/sh\ncat >"%s/mailx.body"\nprintf "%%s\\n" "$@" >"%s/mailx.args"\n' "$MAILCAP" "$MAILCAP" >"$MAILBIN/mailx"
printf '#!/bin/sh\ncat >/dev/null\necho "relay refused" >&2\nexit 1\n' >"$MAILBIN/sendmail_fail"
chmod +x "$MAILBIN"/*
conf_with em email=yes alert_emails="dba@example.com, sec@example.com" alert_from=perms@example.com mail_command="$MAILBIN/sendmail"
rm -f "$MAILCAP"/*
run e_ok --conf "$T/em.conf" --server "$SRV_A" --db orders -o "$OUT/e_ok"
[[ $(rc e_ok) == 0 && -s "$MAILCAP/sendmail.msg" ]] && ok || bad "email = yes: the message goes to sendmail, exit 0" "rc=$(rc e_ok) $(tail -c 300 "$OUT/e_ok.err")"
grep -q -- '-t -i -f perms@example.com' "$MAILCAP/sendmail.args" && ok || bad "sendmail is called with -t -i -f FROM" "$(cat "$MAILCAP/sendmail.args" 2>/dev/null)"
python3 - "$MAILCAP/sendmail.msg" "$(newest e_ok csv)" "$(newest e_ok html)" "$(newest e_ok txt)" <<'PYEOF' && ok || bad "the mail has the recipients, a subject with the row count, and the 3 reports attached unchanged"
import email, sys
from email import policy
m = email.message_from_binary_file(open(sys.argv[1], 'rb'), policy=policy.default)
assert [x.strip() for x in str(m['To']).split(',')] == ['dba@example.com', 'sec@example.com'] and str(m['From']) == 'perms@example.com', (m['To'], m['From'])
assert 'rows' in m['Subject'] and '127.0.0.1' in m['Subject'], m['Subject']
body = m.get_body(preferencelist=('plain',)).get_content()
assert 'Reports:' in body and 'Rows:' in body
atts = {a.get_filename(): a.get_payload(decode=True) for a in m.iter_attachments()}
assert len(atts) == 3, list(atts)
import os
for f in sys.argv[2:]:
    assert atts[os.path.basename(f)] == open(f, 'rb').read(), f
PYEOF
grep -q -- '-VALUE' "$MAILCAP/sendmail.msg" && bad "no secret value is in the mail" || ok
rm -f "$MAILCAP"/*
run e_no --conf "$T/em.conf" --no-email --server "$SRV_A" --db orders -o "$OUT/e_no"
[[ $(rc e_no) == 0 && ! -e "$MAILCAP/sendmail.msg" ]] && ok || bad "--no-email overrides email = yes" "rc=$(rc e_no)"
run e_cli --server "$SRV_A" --db orders --email -o "$OUT/e_cli"
[[ $(rc e_cli) == 2 ]] && grep -q 'alert_emails is empty' "$OUT/e_cli.err" && ok || bad "--email without recipients in the settings exits 2" "rc=$(rc e_cli)"
conf_with em2 mail_command="$MAILBIN/mailx" alert_emails="dba@example.com, sec@example.com" alert_from=perms@example.com
rm -f "$MAILCAP"/*
run e_mailx --conf "$T/em2.conf" --email --server "$SRV_A" --db orders -o "$OUT/e_mailx"
[[ $(rc e_mailx) == 0 && -s "$MAILCAP/mailx.body" ]] && ok || bad "mailx: the summary goes to mail / mailx as text" "rc=$(rc e_mailx) $(tail -c 300 "$OUT/e_mailx.err")"
[[ "$(sed -n 1p "$MAILCAP/mailx.args")" == "-s" && "$(sed -n 2p "$MAILCAP/mailx.args")" == *"rows"* && "$(sed -n 3p "$MAILCAP/mailx.args")" == "-r" && "$(sed -n 5p "$MAILCAP/mailx.args")" == "dba@example.com" && "$(sed -n 6p "$MAILCAP/mailx.args")" == "sec@example.com" ]] && ok || bad "mailx is called as: -s SUBJECT -r FROM RECIPIENTS..." "$(tr '\n' '|' <"$MAILCAP/mailx.args")"
conf_with em3 email=yes alert_emails="dba@example.com" mail_command="$MAILBIN/sendmail_fail"
run e_fail --conf "$T/em3.conf" --server "$SRV_A" --db orders -o "$OUT/e_fail"
[[ $(rc e_fail) == 7 && -n "$(newest e_fail csv)" ]] && grep -q 'e-mail NOT sent' "$OUT/e_fail.err" && grep -q 'relay refused' "$OUT/e_fail.err" && ok || bad "a mail program that fails: reports written, warning, exit 7" "rc=$(rc e_fail) $(tail -c 300 "$OUT/e_fail.err")"
conf_with em4 email=yes alert_emails="dba@example.com" mail_command="$T/no/such/sendmail"
run e_missing --conf "$T/em4.conf" --server "$SRV_A" --db orders -o "$OUT/e_missing"
[[ $(rc e_missing) == 7 ]] && ok || bad "a mail program that does not exist: exit 7" "rc=$(rc e_missing)"
conf_with em5 email=yes alert_emails="dba@example.com" mail_command="$MAILBIN/sendmail_fail"
run e_7over6 --conf "$T/em5.conf" --servers-file "$T/servers_down.txt" --db orders -o "$OUT/e_7over6"
[[ $(rc e_7over6) == 7 ]] && ok || bad "exit 7 wins over exit 6" "rc=$(rc e_7over6)"
conf_with em6 email=yes alert_emails="not an address"
run e_badaddr --conf "$T/em6.conf" --check-conf; [[ $(rc e_badaddr) == 2 ]] && ok || bad "a bad alert_emails entry exits 2"
conf_with em7 email=yes alert_emails="a@b.c" alert_from="x y"
run e_badfrom --conf "$T/em7.conf" --check-conf; [[ $(rc e_badfrom) == 2 ]] && ok || bad "a bad alert_from exits 2"
conf_with em8 mail_command="sendmail -t"
run e_badcmd --conf "$T/em8.conf" --check-conf; [[ $(rc e_badcmd) == 2 ]] && ok || bad "a mail_command with arguments exits 2"
rm -f "$MAILCAP"/*
conf_with em9 email=yes alert_emails="dba@example.com" mail_command="$MAILBIN/sendmail"
run e_multi --conf "$T/em9.conf" --servers-file "$T/servers_down.txt" --db orders -o "$OUT/e_multi"
[[ $(rc e_multi) == 6 ]] && grep -q 'NOT READ' "$MAILCAP/sendmail.msg" && grep -q 'combined' "$MAILCAP/sendmail.msg" && ok || bad "the mail of a several-server run names the server that was not read and the combined report" "rc=$(rc e_multi)"
rm -f "$MAILCAP"/*
run e_role --conf "$T/em9.conf" --server "$SRV_A" --db orders --role app_user -o "$OUT/e_role"
grep -q 'role app_user' "$MAILCAP/sendmail.msg" && ok || bad "the mail says which view it carries"

echo "== --password: precedence, prompt, never logged"
BAD_PW="not-the-password-$RANDOM"
# cli > PGPASSWORD > .pgpass: each run has the right password in exactly one place and a wrong one in the places that must lose
PGPASSFILE=/nonexistent run pw_cli --server "$SRV_A" --db orders --password "$PW_A" -o "$OUT/pw_cli"
[[ $(rc pw_cli) == 0 ]] && ok || bad "--password VALUE logs in (no .pgpass, no PGPASSWORD)" "rc=$(rc pw_cli) $(head -c 300 "$OUT/pw_cli.err")"
grep -q 'auth: --password' "$OUT/pw_cli.err" && ok || bad "the log says the password came from --password"
PGPASSFILE=/nonexistent PGPASSWORD=$BAD_PW run pw_cli_wins --server "$SRV_A" --db orders --password "$PW_A" -o "$OUT/pw_cli_wins"
[[ $(rc pw_cli_wins) == 0 ]] && ok || bad "--password wins over PGPASSWORD" "rc=$(rc pw_cli_wins)"
PGPASSFILE=/nonexistent PGPASSWORD=$PW_A run pw_env --server "$SRV_A" --db orders -o "$OUT/pw_env"
[[ $(rc pw_env) == 0 ]] && grep -q 'auth: PGPASSWORD' "$OUT/pw_env.err" && ok || bad "PGPASSWORD logs in and the log says so" "rc=$(rc pw_env)"
printf '127.0.0.1:%s:*:secaudit_ro:%s\n' "$PORT_A" "$BAD_PW" >"$T/pgpass_bad"; chmod 600 "$T/pgpass_bad"
PGPASSFILE=$T/pgpass_bad PGPASSWORD=$PW_A run pw_env_wins --server "$SRV_A" --db orders -o "$OUT/pw_env_wins"
[[ $(rc pw_env_wins) == 0 ]] && ok || bad "PGPASSWORD wins over a wrong .pgpass" "rc=$(rc pw_env_wins)"
PGPASSFILE=$PGPASS PGPASSWORD=$BAD_PW run pw_env_loses --server "$SRV_A" --db orders -o "$OUT/pw_env_loses"
[[ $(rc pw_env_loses) == 3 ]] && ok || bad "a wrong PGPASSWORD beats a right .pgpass (so the login is refused, exit 3)" "rc=$(rc pw_env_loses)"
PGPASSFILE=$PGPASS run pw_pgpass --server "$SRV_A" --db orders -o "$OUT/pw_pgpass"
[[ $(rc pw_pgpass) == 0 ]] && grep -q 'auth: .pgpass' "$OUT/pw_pgpass.err" && ok || bad ".pgpass alone logs in and the log says so" "rc=$(rc pw_pgpass)"
PATH=$WORK/bin:$PATH PGPASSFILE=/nonexistent PGPASSWORD=$PW_B run pw_over_iam --conf "$T/iam.conf" --server "$SRV_B" --db orders --aws-region eu-west-1 -o "$OUT/pw_over_iam"
[[ $(rc pw_over_iam) == 0 ]] && grep -q 'auth = iam in the settings file is not used' "$OUT/pw_over_iam.err" && ok || bad "PGPASSWORD comes before auth = iam (the token is not requested)" "rc=$(rc pw_over_iam) $(head -c 300 "$OUT/pw_over_iam.err")"
for n in pw_cli pw_cli_wins pw_env pw_env_wins pw_pgpass; do
    ! grep -q -e "$PW_A" -e "$BAD_PW" "$OUT/$n.out" "$OUT/$n.err" "$OUT/$n"/* && ok || bad "no password in the output or reports of $n"
done
# --password=VALUE form and a bash -x trace: the value is in no trace line
PGPASSFILE=/nonexistent bash -x "$ROOT/pg_perms_inventory.sh" --server "$SRV_A" --db orders --password="$PW_A" -o "$OUT/pw_trace" >"$OUT/pw_trace.out" 2>"$OUT/pw_trace.err" </dev/null
TRACE_RC=$?
[[ $TRACE_RC == 0 ]] && ok || bad "--password=VALUE with bash -x still works" "$(tail -n 3 "$OUT/pw_trace.err")"
! grep -q -e "$PW_A" "$OUT/pw_trace.err" "$OUT/pw_trace.out" && ok || bad "the password is in a bash -x trace"
[[ $(grep -c '^+' "$OUT/pw_trace.err") -gt 50 ]] && ok || bad "the bash -x trace really was on (more than 50 trace lines)"
PGPASSFILE=/nonexistent PATH=$WORK/bin:$PATH bash -x "$ROOT/pg_perms_inventory.sh" --conf "$T/iam.conf" --server "$SRV_B" --db orders --aws-region eu-west-1 -o "$OUT/iam_trace" >"$OUT/iam_trace.out" 2>"$OUT/iam_trace.err" </dev/null
! grep -q -e "$PW_B" "$OUT/iam_trace.err" && ok || bad "the IAM token is in a bash -x trace"
# the prompt, on a real terminal (pty); typing nothing is refused
cat >"$T/pty_run.py" <<'PY'
import os, pty, sys, select, time
password, *cmd = sys.argv[1:]
pid, fd = pty.fork()
if pid == 0:
    os.execv(cmd[0], cmd)
buf = b""; sent = False; deadline = time.time() + 60
while time.time() < deadline:
    r, _, _ = select.select([fd], [], [], 1)
    if r:
        try: d = os.read(fd, 4096)
        except OSError: break
        if not d: break
        buf += d
        if not sent and b"Password for" in buf:
            os.write(fd, password.encode() + b"\n"); sent = True
    else:
        try:
            done, status = os.waitpid(pid, os.WNOHANG)
            if done: break
        except ChildProcessError: break
_, status = os.waitpid(pid, 0) if True else (0, 0)
sys.stdout.write(buf.decode(errors="replace"))
sys.exit(os.waitstatus_to_exitcode(status))
PY
PGPASSFILE=/nonexistent python3 "$T/pty_run.py" "$PW_A" "$ROOT/pg_perms_inventory.sh" --server "$SRV_A" --db orders --password -o "$OUT/pw_prompt" >"$OUT/pw_prompt.out" 2>&1
PROMPT_RC=$?
[[ $PROMPT_RC == 0 ]] && ok || bad "--password with no value asks on the terminal and logs in" "$(tail -n 5 "$OUT/pw_prompt.out")"
grep -q 'Password for secaudit_ro' "$OUT/pw_prompt.out" && ok || bad "the prompt names the login"
! grep -q -e "$PW_A" "$OUT/pw_prompt.out" && ok || bad "the typed password is not echoed"
PGPASSFILE=/nonexistent python3 "$T/pty_run.py" "" "$ROOT/pg_perms_inventory.sh" --server "$SRV_A" --db orders --password -o "$OUT/pw_prompt0" >"$OUT/pw_prompt0.out" 2>&1
PROMPT0_RC=$?
[[ $PROMPT0_RC == 1 ]] && grep -q 'no password was typed' "$OUT/pw_prompt0.out" && ok || bad "an empty typed password exits 1" "$(tail -n 3 "$OUT/pw_prompt0.out")"
run c_pw --check-conf --server "$SRV_A" --db orders --password "$PW_A"
grep -q 'Password comes from: --password' "$OUT/c_pw.out" && ! grep -q "$PW_A" "$OUT/c_pw.out" && ok || bad "--check-conf names the password source and never shows it"

echo "== mixed-case, spaced, dashed and quoted role names; a checked database with no facts"
psql -X -q -h "$T/sock_a" -p "$PORT_A" -U postgres -d postgres -v ON_ERROR_STOP=1 <<'SQL' >"$T/case_setup.log" 2>&1 || bad "case_db setup" "$(tail -n 3 "$T/case_setup.log")"
CREATE ROLE "MixedOwner" NOLOGIN;
CREATE ROLE "sp ace" LOGIN;
CREATE ROLE "da-sh" NOLOGIN;
CREATE ROLE "qu""ote" NOLOGIN;
CREATE ROLE "Grp Mixed" NOLOGIN;
GRANT "Grp Mixed" TO "sp ace";
CREATE DATABASE case_db OWNER "MixedOwner";
SQL
psql -X -q -h "$T/sock_a" -p "$PORT_A" -U postgres -d case_db -v ON_ERROR_STOP=1 <<'SQL' >>"$T/case_setup.log" 2>&1 || bad "case_db objects" "$(tail -n 3 "$T/case_setup.log")"
CREATE SCHEMA "Sales Dept" AUTHORIZATION "MixedOwner";
CREATE TABLE "Sales Dept"."Order Lines"(id int);
ALTER TABLE "Sales Dept"."Order Lines" OWNER TO "MixedOwner";
CREATE SCHEMA "da-sh_schema" AUTHORIZATION "da-sh";
CREATE TABLE "da-sh_schema".items(id int);
ALTER TABLE "da-sh_schema".items OWNER TO "da-sh";
GRANT USAGE ON SCHEMA "Sales Dept" TO "sp ace", "da-sh", "qu""ote", "Grp Mixed";
GRANT SELECT ON "Sales Dept"."Order Lines" TO "Grp Mixed", "qu""ote";
ALTER DEFAULT PRIVILEGES FOR ROLE "MixedOwner" IN SCHEMA "Sales Dept" GRANT SELECT ON TABLES TO "da-sh";
SQL
run case --server "$SRV_A" --db case_db -o "$OUT/case"
[[ $(rc case) == 0 ]] && ok || bad "run on the database with odd role names exits 0" "rc=$(rc case) $(head -c 300 "$OUT/case.err")"
CSV_C=$(newest case csv)
jqok "odd names: the mixed-case owner owns the schema" "$CSV_C" 'any(.[]; .level=="schema" and .schema=="Sales Dept" and .grantee=="MixedOwner" and .privilege=="OWNER")'
jqok "odd names: the mixed-case owner owns the tables once (owners_once)" "$CSV_C" 'any(.[]; .level=="object" and .schema=="Sales Dept" and .grantee=="MixedOwner" and .privilege=="OWNER")'
jqok "odd names: a role with a space has its USAGE row" "$CSV_C" 'any(.[]; .level=="schema" and .schema=="Sales Dept" and .grantee=="sp ace" and .privilege=="USAGE" and .access_path=="direct")'
jqok "odd names: a quoted role name (qu\"ote) has SELECT on the table" "$CSV_C" 'any(.[]; .level=="object" and .object=="Order Lines" and .grantee=="qu\"ote" and .privilege=="SELECT")'
jqok "odd names: the chain through a mixed-case group with a space is shown" "$CSV_C" 'any(.[]; .level=="object" and .object=="Order Lines" and .grantee=="sp ace" and .access_path=="sp ace → Grp Mixed")'
jqok "odd names: a dashed owner owns its schema and objects" "$CSV_C" 'any(.[]; .level=="schema" and .schema=="da-sh_schema" and .grantee=="da-sh" and .privilege=="OWNER") and any(.[]; .level=="object" and .schema=="da-sh_schema" and .grantee=="da-sh" and .privilege=="OWNER")'
jqok "odd names: default privileges for a dashed role, created by a mixed-case role" "$CSV_C" 'any(.[]; .level=="default" and .grantee=="da-sh" and (.notes|test("created by MixedOwner")))'
grep -q 'database case_db: 3 schemas, 2 tables' "$OUT/case.err" && ok || bad "the log counts the schemas and tables of the database" "$(grep 'database case_db' "$OUT/case.err")"

# a checked database that returns no facts (schema_include matches nothing): loud, visible in the lists, exit 0
conf_with nomatch schema_include=zzz_matches_nothing
run zero --conf "$T/nomatch.conf" --server "$SRV_A" --db case_db -o "$OUT/zero"
[[ $(rc zero) == 0 ]] && ok || bad "a checked database with 0 schemas still exits 0" "rc=$(rc zero)"
grep -q 'WARN.*case_db: checked, but 0 schemas were returned' "$OUT/zero.err" && ok || bad "a checked database with 0 schemas gives a warning" "$(head -c 300 "$OUT/zero.err")"
grep -q 'left out by schema_include / schema_exclude: 3 schemas' "$OUT/zero.err" && ok || bad "the schemas left out by the filters are counted" "$(grep 'left out' "$OUT/zero.err")"
grep -q 'Checked, 0 objects' "$(newest zero html)" && ok || bad "the HTML database list says: Checked, 0 objects"
grep -q 'checked, 0 objects' "$(newest zero txt)" && grep -q '^Left out: ' "$(newest zero txt)" && ok || bad "the text database list says: checked, 0 objects, and the header says what was left out"
jqok "no schema, default, fdw or table-like row for the empty database" "$(newest zero csv)" 'all(.[]; if .level == "object" then .object_type == "language" else (.level | IN("schema","default","fdw")) | not end)'
# a database with objects but none of them visible is not "empty": only the real 0-objects case is flagged
! grep -q 'Checked, 0 objects' "$(newest case html)" && ok || bad "a database with objects is not flagged as 0 objects"

# the checks themselves: broken steps (a stand-in jq that breaks one step on request) must stop the run, exit 3, nothing written
SHIM=$T/shim; mkdir -p "$SHIM"; echo '{}' >"$T/emptyobj.json"; REALJQ=$(command -v jq)
cat >"$SHIM/jq" <<SHIMEOF
#!/usr/bin/env bash
# test double for jq: JQ_BREAK=merge | regex | bundle breaks that one step, otherwise it is the real jq
case "\${JQ_BREAK:-}" in
  merge)  if [[ "\$*" == *"[inputs] as"* ]]; then echo '{}'; exit 0; fi ;;
  regex)  if [[ "\$*" == *glob2re* ]]; then echo '[]'; exit 0; fi ;;
  bundle) if [[ "\$*" == *inventory.jq* ]]; then
            new=(); i=1
            while (( i <= \$# )); do
              a=\${!i}; n=\$((i + 1))
              if [[ \$a == --slurpfile && \${!n} == dbf ]]; then new+=("\$a" dbf "$T/emptyobj.json"); i=\$((i + 3)); continue; fi
              new+=("\$a"); i=\$((i + 1))
            done
            exec "$REALJQ" "\${new[@]}"
          fi ;;
esac
exec "$REALJQ" "\$@"
SHIMEOF
chmod +x "$SHIM/jq"
JQ_BREAK=merge PATH=$SHIM:$PATH run g_merge --server "$SRV_A" --db case_db -o "$OUT/g_merge"
[[ $(rc g_merge) == 3 ]] && grep -q 'internal check failed: the merged facts cover \[\] but the checked databases are \["case_db"\]' "$OUT/g_merge.err" && ok || bad "key mismatch guard: merged facts without the checked database stop the run (exit 3)" "rc=$(rc g_merge) $(head -c 300 "$OUT/g_merge.err")"
[[ -z "$(ls "$OUT/g_merge" 2>/dev/null)" ]] && ok || bad "key mismatch guard: no report is written"
JQ_BREAK=regex PATH=$SHIM:$PATH run g_regex --server "$SRV_A" --db case_db -o "$OUT/g_regex"
[[ $(rc g_regex) == 3 ]] && grep -q 'regular expression' "$OUT/g_regex.err" && ok || bad "empty regex array guard (exit 3)" "rc=$(rc g_regex) $(head -c 300 "$OUT/g_regex.err")"
JQ_BREAK=bundle PATH=$SHIM:$PATH run g_bundle --server "$SRV_A" --db case_db -o "$OUT/g_bundle"
[[ $(rc g_bundle) == 3 ]] && grep -q 'built without the facts of checked database(s): case_db' "$OUT/g_bundle.err" && ok || bad "a bundle without the facts of a checked database stops the run (exit 3)" "rc=$(rc g_bundle) $(head -c 300 "$OUT/g_bundle.err")"
conf_with noinc schema_include=","
run c_noinc --conf "$T/noinc.conf" --check-conf;  [[ $(rc c_noinc) == 2 ]] && grep -q 'schema_include' "$OUT/c_noinc.err" && ok || bad "schema_include with no pattern exits 2" "rc=$(rc c_noinc)"
conf_with noexc schema_exclude=" , "
run c_noexc --conf "$T/noexc.conf" --check-conf;  [[ $(rc c_noexc) == 2 ]] && grep -q 'schema_exclude' "$OUT/c_noexc.err" && ok || bad "schema_exclude with only commas exits 2" "rc=$(rc c_noexc)"
# the inventory never assumes a database was checked: no check result = not checked (the HTML used to say "N checked" then)
psql -X -q -At -h "$T/sock_a" -p "$PORT_A" -U postgres -d postgres -v ON_ERROR_STOP=1 -v stmt_timeout=30s -f "$ROOT/lib/facts.sql" >"$T/facts_a.json"
jq --argjson inc '["*"]' --argjson exc '[]' --argjson full '[]' --argjson masks '[]' --argjson scope '["case_db"]' \
    --argjson status '{}' --argjson owners_once true --argjson collapse true --argjson names_max 25 --slurpfile dbf "$T/emptyobj.json" -L "$ROOT/lib" --arg role "" \
    --argjson with_public false --argjson target null --argjson risky '[]' --arg members_of "" --arg host h --argjson port 1 --arg collected c -f "$ROOT/lib/inventory.jq" "$T/facts_a.json" >"$T/nostatus.json" 2>"$T/nostatus.err"
jq -e '.summary.checked == 0 and .summary.not_checked == 1 and (.databases[0].reason | test("no check result"))' "$T/nostatus.json" >/dev/null 2>&1 && ok || bad "a database without a check result is NOT checked" "$(head -c 300 "$T/nostatus.err")"

# the roles a role belongs to (lib/members.jq belongs_all) on hand-made data: a membership cycle (PostgreSQL refuses one, a damaged catalog
# or a future version might not), PG16 per-grant INHERIT / SET on different hops, admin option on a later hop, two routes to one role
cat >"$T/rv_facts.json" <<'JSONEOF'
{"roles": [{"name": "a", "login": true}, {"name": "b"}, {"name": "c", "super": true}, {"name": "d", "createrole": true}, {"name": "full"}],
 "memberships": [{"member": "a", "grp": "b", "inherit": true, "set": true, "admin": false},
                 {"member": "b", "grp": "a", "inherit": true, "set": true, "admin": false},
                 {"member": "b", "grp": "c", "inherit": true, "set": false, "admin": true},
                 {"member": "a", "grp": "d", "inherit": false, "set": true, "admin": false},
                 {"member": "b", "grp": "d", "inherit": true, "set": true, "admin": false},
                 {"member": "d", "grp": "full", "inherit": true, "set": true, "admin": false}]}
JSONEOF
jq -L "$ROOT/lib" 'include "members"; belongs_all(.; ["full"]; ["createrole"])' "$T/rv_facts.json" >"$T/rv_out.json" 2>"$T/rv_out.err" && ok || bad "belongs_all runs on a membership cycle" "$(head -c 300 "$T/rv_out.err")"
check "cycle: a belongs to b, c, d and full, never to itself" jq -e '(.a | map(.role) | sort) == ["b","c","d","full"]' "$T/rv_out.json"
check "cycle: b belongs to a (the cycle back) once" jq -e '[.b[] | select(.role == "a")] | length == 1' "$T/rv_out.json"
check "no SET on the hop to a superuser: no SUPERUSER flag, admin option carried" jq -e '(.a[] | select(.role == "c")) | .set == false and .risky == [] and .admin == true' "$T/rv_out.json"
check "two routes to d: direct (no INHERIT) and via b; INHERIT and SET from either route" jq -e '(.a[] | select(.role == "d")) | .how == "direct (no INHERIT); via b" and .inherits and .set and .risky == ["CREATEROLE (by SET ROLE d)"]' "$T/rv_out.json"
check "full access gained through a nested role" jq -e '(.a[] | select(.role == "full")) | .risky == ["full (full access)"] and .direct == false' "$T/rv_out.json"

echo "== --debug, symbolic link, rows left out by the role filters"
mkdir -p "$T/tmpd"
TMPDIR=$T/tmpd PGPASSFILE=/nonexistent PGPASSWORD=$PW_A run dbg --server "$SRV_A" --db orders -u secaudit_super --debug -o "$OUT/dbg"
[[ $(rc dbg) == 0 ]] && ok || bad "--debug run exits 0" "rc=$(rc dbg) $(head -c 300 "$OUT/dbg.err")"
DBGDIR=""; for d in "$OUT"/dbg/debug_*; do [[ -d "$d" ]] && DBGDIR=$d; done
[[ -d "$DBGDIR" ]] && ok || bad "--debug writes a debug folder under the output folder"
[[ "$(stat -c %a "$DBGDIR")" == 700 ]] && ok || bad "the debug folder is mode 700" "$(stat -c %a "$DBGDIR")"
[[ -z "$(find "$DBGDIR" -type f ! -perm 600)" ]] && ok || bad "the debug files are mode 600" "$(find "$DBGDIR" -type f ! -perm 600 | head -n2)"
for f in README.txt versions.txt settings.txt scope.json status.json schema_inc.json schema_exc.json databases.json dbfacts.json facts_counts.json summary.json; do
    [[ -s "$DBGDIR/$f" ]] && ok || bad "debug folder has $f"
done
ls "$DBGDIR"/db_1_orders.json >/dev/null 2>&1 && ok || bad "debug folder has the raw facts of the database (db_1_orders.json)"
jq -e 'keys == ["orders"] and (.orders.schemas | length) > 0' "$DBGDIR/dbfacts.json" >/dev/null && ok || bad "debug dbfacts.json has the checked database and its schemas"
[[ "$(cat "$DBGDIR/schema_inc.json")" == '["^.*$"]' ]] && ok || bad "debug schema_inc.json shows the include regex" "$(cat "$DBGDIR/schema_inc.json")"
jq -e '.summary.schema_rows > 0 and .databases[0].n_schemas > 0' "$DBGDIR/summary.json" >/dev/null && ok || bad "debug summary.json has the bundle summary and the counts"
grep -q '^psql:' "$DBGDIR/versions.txt" && grep -q '^jq:' "$DBGDIR/versions.txt" && ok || bad "debug versions.txt lists psql and jq"
! grep -r -q -e "$PW_A" -e '-VALUE' "$DBGDIR" && ok || bad "no password or secret value anywhere in the debug folder"
grep -q 'api_key=\*\*\*\*\*\*\*\*' "$DBGDIR/dbfacts.json" && ! grep -q 'wrapper-key' "$DBGDIR/dbfacts.json" && ok || bad "the secret option values are masked in the debug facts"
grep -q -- "--debug: debug folder: $DBGDIR" "$OUT/dbg.err" && ok || bad "--debug prints the debug folder path"
KEPT=$(sed -n 's/.*--debug: temporary folder kept: \([^ ]*\) .*/\1/p' "$OUT/dbg.err")
[[ -n "$KEPT" && -d "$KEPT" ]] && ok || bad "--debug keeps the temporary folder and prints its path" "$KEPT"
! grep -r -q -e "$PW_A" -e '-VALUE' "$KEPT" && ok || bad "no password or secret value in the kept temporary folder"
[[ -f "$DBGDIR.tar.gz" ]] && ok || bad "--debug writes a .tar.gz of the debug folder"
rm -rf -- "$KEPT"
TMPDIR=$T/tmpd PGPASSFILE=$PGPASS run nodbg --server "$SRV_A" --db orders -o "$OUT/nodbg"
[[ -z "$(ls "$T/tmpd")" ]] && ok || bad "without --debug the temporary folder is removed" "$(ls "$T/tmpd")"
[[ -z "$(ls -d "$OUT"/nodbg/debug_* 2>/dev/null)" ]] && ok || bad "without --debug no debug folder is written"
# a failing run keeps its temporary folder too
JQ_BREAK=merge PATH=$SHIM:$PATH TMPDIR=$T/tmpd run dbg_fail --server "$SRV_A" --db case_db --debug -o "$OUT/dbg_fail"
KEPT2=$(sed -n 's/.*--debug: temporary folder kept: \([^ ]*\) .*/\1/p' "$OUT/dbg_fail.err")
[[ $(rc dbg_fail) == 3 && -d "$KEPT2" ]] && ok || bad "a run stopped by a check keeps its temporary folder with --debug" "rc=$(rc dbg_fail)"
ls "$OUT"/dbg_fail/debug_*/dbfacts.json >/dev/null 2>&1 && ok || bad "a run stopped by a check still wrote the debug folder"
rm -rf -- "$KEPT2"
# started through a symbolic link, from another folder: lib/ and the settings file are found next to the real script
mkdir -p "$T/linkdir"; ln -sf "$ROOT/pg_perms_inventory.sh" "$T/linkdir/inv"
( cd "$T/linkdir" && "./inv" --server "$SRV_A" --db orders -o "$OUT/symlink" >"$OUT/symlink.out" 2>"$OUT/symlink.err" </dev/null; echo $? >"$OUT/symlink.rc" )
[[ $(rc symlink) == 0 ]] && ok || bad "the script started through a symbolic link works" "rc=$(rc symlink) $(head -c 300 "$OUT/symlink.err")"
# lib/ missing: a clear message at once
mkdir -p "$T/nolib"; cp "$ROOT/pg_perms_inventory.sh" "$ROOT/pg_perms_inventory.conf" "$T/nolib/"
( cd "$T/nolib" && ./pg_perms_inventory.sh --server "$SRV_A" --db orders >"$OUT/nolib.out" 2>"$OUT/nolib.err" </dev/null; echo $? >"$OUT/nolib.rc" )
[[ $(rc nolib) == 1 ]] && grep -q 'cannot find the lib folder' "$OUT/nolib.err" && ok || bad "a missing lib folder exits 1 with a clear message" "rc=$(rc nolib)"
# rows left out by the role filters are counted
grep -q 'left out by role_include / role_exclude: [1-9][0-9]* rows' "$OUT/a.err" && ok || bad "the log says how many rows role_exclude left out" "$(grep 'left out' "$OUT/a.err")"
grep -q '^Left out: .*rows left out by role_include / role_exclude' "$TXT_A" && ok || bad "the text report header says how many rows role_exclude left out"
grep -q 'rows left out by role_include / role_exclude' "$HTML_A" && ok || bad "the HTML says how many rows role_exclude left out"
conf_with allroles role_exclude=
run allroles --conf "$T/allroles.conf" --server "$SRV_A" --db orders -o "$OUT/allroles"
! grep -q 'left out by role_include' "$OUT/allroles.err" && ok || bad "no 'left out' line when role_exclude is empty"

echo "== role members: --members-of and the clickable role names (nested roles, tests/fixture_members.sql)"
# the same checks on server A and on server B (the two may be different PostgreSQL versions)
members_suite() {
    local tag=$1 srv=$2 port=$3 major=$4 pw=$5 sock=$6 pre="members $1:"
    psql -X -q -h "$sock" -p "$port" -U postgres -d postgres -v ON_ERROR_STOP=1 -f "$ROOT/tests/fixture_members.sql" >"$T/fixture_members_$tag.log" 2>&1 \
        || { bad "$pre the members fixture loads" "$(head -c 300 "$T/fixture_members_$tag.log")"; return; }
    # one session of mt_conn stays open while the tests run: "connected now = yes" for exactly that login
    ( timeout 300 psql -X -q -h "$sock" -p "$port" -U mt_conn -d postgres -c 'select pg_sleep(280)' >/dev/null 2>&1 & )
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        [[ "$(psql -X -At -h "$sock" -p "$port" -U postgres -d postgres -c "select count(*) from pg_stat_activity where usename = 'mt_conn'")" == 1 ]] && break; sleep 0.3
    done

    # --- the audit login cannot see other sessions: connected now is "unknown", never a wrong "no"
    run "m_${tag}_ro" --server "$srv" --db orders --members-of mt_target -o "$OUT/m_${tag}_ro"
    [[ $(rc "m_${tag}_ro") == 0 ]] && ok || bad "$pre --members-of exits 0" "rc=$(rc "m_${tag}_ro") $(head -c 300 "$OUT/m_${tag}_ro.err")"
    local csv html txt hdr col row; csv=$(newest "m_${tag}_ro" csv); html=$(newest "m_${tag}_ro" html); txt=$(newest "m_${tag}_ro" txt)
    [[ -n "$csv" && -n "$html" && -n "$txt" ]] && ok || bad "$pre csv, html and txt are written"
    mapfile -t PRINTED < <(printed_paths "m_${tag}_ro")
    [[ ${#PRINTED[@]} == 3 && "${PRINTED[0]}" == /* && -s "${PRINTED[0]}" ]] && ok || bad "$pre the full output paths are printed" "${PRINTED[*]}"
    case "$csv" in *members-of-mt_target_*) ok ;; *) bad "$pre the file name says members-of-mt_target" "$csv" ;; esac
    [[ $(head -c 3 "$csv" | od -An -tx1 | tr -d ' \n') == efbbbf ]] && ok || bad "$pre CSV starts with a UTF-8 BOM"
    head -n1 "$csv" | grep -q '^.\?"server","port","role","member","member_type","can_login","how_it_got_in","membership_chain","inherits_without_set_role","admin_option","connected_now","risky_flags","stale_flags","collected_at","direction","set_role"$' && ok || bad "$pre CSV header (the older columns first, direction and set_role last)" "$(head -n1 "$csv")"
    ! grep -qi 'region' "$csv" && ok || bad "$pre no region noise in the CSV"
    grep -q "\"=\"\"$port\"\"\"" "$csv" && ok || bad "$pre the port is Excel-safe (=\"port\")"
    grep -q '"=""=mt_formula"""' "$csv" && ok || bad "$pre a member name starting with = is written as =\"...\""
    ! grep -q '^"[^"]*","[^"]*","mt_target","=mt_formula"' "$csv" && ok || bad "$pre a formula-looking member name never reaches Excel unprotected"
    local want='["=\"=mt_formula\"","mt_<i>x","mt_adm","mt_admin","mt_both","mt_conn","mt_cr","mt_cr_via","mt_crgrp","mt_deep","mt_direct","mt_expired","mt_group_g","mt_group_ng","mt_noinh","mt_super","mt_via_adm","mt_viag"'
    if (( major >= 16 )); then want+=',"mt_noset","mt_nosetcr"'; fi
    want+=']'
    jqok "$pre every member, nested ones too, once each: $want" "$csv" "(map(.member) | sort) == ($want | sort)"
    jqok "$pre a role that belongs to nothing has members rows only" "$csv" 'all(.[]; .direction=="members" and .role=="mt_target")'
    jqok "$pre a role hidden by role_exclude (rds*) is not listed" "$csv" 'all(.[]; .member != "rds_mt_member")'
    jqok "$pre the target is never its own member" "$csv" 'all(.[]; .member != .role)'
    jqok "$pre a direct member" "$csv" 'any(.[]; .member=="mt_direct" and .member_type=="login" and .can_login=="yes" and .how_it_got_in=="direct" and .membership_chain=="mt_direct → mt_target" and .inherits_without_set_role=="yes" and .admin_option=="no")'
    jqok "$pre a member through a group names the group" "$csv" 'any(.[]; .member=="mt_viag" and .how_it_got_in=="via mt_group_g" and .membership_chain=="mt_viag → mt_group_g → mt_target")'
    jqok "$pre a two-step route" "$csv" 'any(.[]; .member=="mt_deep" and .how_it_got_in=="via mt_group_ng" and .member_type=="login")'
    jqok "$pre a group is shown as a group that cannot log in" "$csv" 'any(.[]; .member=="mt_group_g" and .member_type=="group" and .can_login=="no" and .connected_now=="")'
    jqok "$pre direct and through a group: one row, both routes joined" "$csv" '[.[] | select(.member=="mt_both")] | length == 1 and (.[0].how_it_got_in=="direct; via mt_group_g") and (.[0].membership_chain=="mt_both → mt_target; mt_both → mt_group_g → mt_target")'
    jqok "$pre a member that does not inherit" "$csv" 'any(.[]; .member=="mt_noinh" and .inherits_without_set_role=="no" and (.how_it_got_in|test("no INHERIT")))'
    if (( major >= 16 )); then
        jqok "$pre PG16+: a grant without SET says so" "$csv" 'any(.[]; .member=="mt_noset" and (.how_it_got_in|test("no SET")) and .inherits_without_set_role=="yes")'
    fi
    if (( major >= 16 )); then
        jqok "$pre PG16+: CREATEROLE through a membership without SET is not usable, so not flagged" "$csv" 'any(.[]; .member=="mt_nosetcr" and .risky_flags=="" and (.how_it_got_in|test("no SET")))'
    fi
    jqok "$pre ADMIN OPTION" "$csv" 'any(.[]; .member=="mt_admin" and .admin_option=="yes") and any(.[]; .member=="mt_direct" and .admin_option=="no")'
    jqok "$pre a superuser can grant any role" "$csv" 'any(.[]; .member=="mt_super" and (.admin_option|test("^yes \\(superuser")))'
    jqok "$pre risky: SUPERUSER" "$csv" 'any(.[]; .member=="mt_super" and (.risky_flags|test("SUPERUSER")))'
    jqok "$pre risky: rds_superuser member (full_access_roles), direct and through a group" "$csv" 'any(.[]; .member=="mt_adm" and .risky_flags=="rds_superuser member") and any(.[]; .member=="mt_via_adm" and .risky_flags=="rds_superuser member via mt_adm")'
    jqok "$pre risky: CREATEROLE held, and CREATEROLE through a group" "$csv" 'any(.[]; .member=="mt_cr" and .risky_flags=="CREATEROLE") and any(.[]; .member=="mt_cr_via" and .risky_flags=="member of mt_crgrp (CREATEROLE)")'
    jqok "$pre a member with nothing risky has an empty risky column" "$csv" 'any(.[]; .member=="mt_direct" and .risky_flags=="") and any(.[]; .member=="mt_viag" and .risky_flags=="")'
    jqok "$pre stale: password expired (with the date), connection limit 0" "$csv" 'any(.[]; .member=="mt_expired" and .stale_flags=="password expired 2020-01-01") and any(.[]; .member=="mt_direct" and .stale_flags=="connection limit 0")'
    jqok "$pre stale: a NOLOGIN group with members and no grants" "$csv" 'any(.[]; .member=="mt_group_ng" and .stale_flags=="NOLOGIN group, 1 member, no grants found")'
    jqok "$pre a NOLOGIN group that holds a grant is not stale" "$csv" 'any(.[]; .member=="mt_group_g" and .stale_flags=="")'
    jqok "$pre a login is never flagged as a NOLOGIN group" "$csv" 'all(.[]; .member_type=="group" or (.stale_flags | test("NOLOGIN") | not))'
    jqok "$pre connected now is unknown when the login cannot see other sessions" "$csv" 'all(.[]; .member_type=="group" or .connected_now=="unknown")'
    # text and HTML
    grep -q '^View:        members of role mt_target' "$txt" && ok || bad "$pre the text report names the view"
    grep -q '^Totals:      [0-9]* members of mt_target' "$txt" && ok || bad "$pre the text report has the totals line"
    grep -q '^Members of mt_target$' "$txt" && grep -q 'CONNECTED NOW' "$txt" && ok || bad "$pre the text report has the members table"
    ! grep -q '^Databases$' "$txt" && ok || bad "$pre the text members view has no database list"
    hdr=$(grep -m1 '^  MEMBER ' "$txt"); col=${hdr%%CAN LOG IN*}; row=$(grep -A1 -m1 '^  MEMBER ' "$txt" | tail -n1)
    [[ "${row:${#col}:2}" == "ye" || "${row:${#col}:2}" == "no" ]] && ok || bad "$pre the text table columns line up" "$hdr / $row"
    grep -q '\[RISK: SUPERUSER' "$txt" && grep -q '\[STALE: password expired 2020-01-01\]' "$txt" && ok || bad "$pre the text report shows the risky and stale flags"
    grep -q '<table class="members">' "$html" && grep -q 'View: members of role mt_target' "$html" && ok || bad "$pre the HTML has the members table and names the view"
    ! grep -q 'class="dbpick"' "$html" && ! grep -q '<div class="toolbar">' "$html" && ok || bad "$pre the members page has no filter bar and no clickable database rows"
    grep -q 'mt_&lt;i&gt;x' "$html" && ! grep -q 'mt_<i>x' "$html" && ok || bad "$pre HTML escapes a member name"
    grep -q 'class="pill risk"' "$html" && grep -q 'class="pill stale"' "$html" && ok || bad "$pre the HTML shows risky and stale pills"
    ! grep -q -e "$pw" "$csv" "$html" "$txt" "$OUT/m_${tag}_ro.err" && ok || bad "$pre no password in the output"
    grep -q 'connected now: unknown' "$OUT/m_${tag}_ro.err" && ok || bad "$pre the log says why connected now is unknown"
    # a login that can see every session: connected now yes / no
    PGPASSFILE=/nonexistent PGPASSWORD=$pw run "m_${tag}_su" --server "$srv" --db orders -u secaudit_super --members-of mt_target -o "$OUT/m_${tag}_su"
    [[ $(rc "m_${tag}_su") == 0 ]] && ok || bad "$pre superuser login: exits 0" "$(head -c 300 "$OUT/m_${tag}_su.err")"
    csv=$(newest "m_${tag}_su" csv)
    jqok "$pre connected now: yes for the login with a session, no for the others, empty for groups" "$csv" 'any(.[]; .member=="mt_conn" and .connected_now=="yes") and any(.[]; .member=="mt_direct" and .connected_now=="no") and any(.[]; .member=="mt_adm" and .connected_now=="")'
    # a member count that fits the log, and a role with no member
    grep -q 'members of mt_target: [0-9]* (' "$OUT/m_${tag}_ro.err" && ok || bad "$pre the log has the member count"
    run "m_${tag}_none" --server "$srv" --db orders --members-of mt_deep -o "$OUT/m_${tag}_none"
    [[ $(rc "m_${tag}_none") == 0 ]] && grep -q '(no members)' "$(newest "m_${tag}_none" txt)" && ok || bad "$pre a role with no member: report says so, exit 0"
    jqok "$pre a role with no member: no members rows, only the roles it belongs to" "$(newest "m_${tag}_none" csv)" 'all(.[]; .direction == "belongs_to" and .member == "mt_deep") and (map(.role) | sort) == ["mt_group_ng", "mt_target"]'
    # a role that role_exclude hides can still be asked for (rds_superuser is the main use); its hidden members stay hidden
    run "m_${tag}_rds" --server "$srv" --db orders --members-of rds_superuser -o "$OUT/m_${tag}_rds"
    [[ $(rc "m_${tag}_rds") == 0 ]] && ok || bad "$pre --members-of rds_superuser works although role_exclude hides rds*" "$(head -c 300 "$OUT/m_${tag}_rds.err")"
    jqok "$pre rds_superuser: mt_adm and, through it, mt_via_adm" "$(newest "m_${tag}_rds" csv)" 'any(.[]; .member=="mt_adm" and .how_it_got_in=="direct") and any(.[]; .member=="mt_via_adm" and .how_it_got_in=="via mt_adm") and all(.[]; .member != "rdsadmin")'
    # risky_attributes comes from the settings file
    conf_with "m_${tag}_noattr" risky_attributes=
    run "m_${tag}_noattr" --conf "$T/m_${tag}_noattr.conf" --server "$srv" --db orders --members-of mt_target -o "$OUT/m_${tag}_noattr"
    jqok "$pre risky_attributes empty: CREATEROLE is not flagged, SUPERUSER still is" "$(newest "m_${tag}_noattr" csv)" 'any(.[]; .member=="mt_cr" and .risky_flags=="") and any(.[]; .member=="mt_super" and .risky_flags=="SUPERUSER")'
    conf_with "m_${tag}_createdb" risky_attributes=createdb
    run "m_${tag}_createdb" --conf "$T/m_${tag}_createdb.conf" --server "$srv" --db orders --members-of mt_target -o "$OUT/m_${tag}_createdb"
    jqok "$pre risky_attributes = createdb (any case) flags CREATEDB, not CREATEROLE" "$(newest "m_${tag}_createdb" csv)" 'all(.[]; .risky_flags | test("CREATEROLE") | not)'
    # the full report: role names that have members are clickable
    run "m_${tag}_full" --server "$srv" --db orders -o "$OUT/m_${tag}_full"
    html=$(newest "m_${tag}_full" html)
    grep -q '"mt_target":{"m":\[{' "$html" && ok || bad "$pre the full report carries the members of mt_target as data"
    grep -q '"mt_deep":{"m":\[\],"b":\[{"role":"mt_group_ng"' "$html" && ok || bad "$pre a login with no members carries the roles it belongs to"
    ! grep -q '"postgres":{"m"' "$html" && ok || bad "$pre a role with no members that belongs to nothing has no panel"
    ! grep -q -e 'data-text=' -e '<template data-members-for' -e '<tr data-role' "$html" && ok || bad "$pre the rows are data, not HTML (no per-row markup or search text)"
    ! grep -q 'mt_<i>x' "$html" && grep -q 'mt_\\u003ci>x' "$html" && ok || bad "$pre a < in the data is written as \\u003c"
    grep -q 'Click &#9656; on a role in the server rows to see its members and the roles it belongs to' "$html" && ok || bad "$pre the full report says how to open the panel"
    [[ "$(grep -c '<script' "$html")" == 1 ]] && ok || bad "$pre the members need no extra script block"
    # the other direction: the roles a role belongs to (rv_* in tests/fixture_members.sql)
    run "m_${tag}_rv" --server "$srv" --db orders --members-of rv_login -o "$OUT/m_${tag}_rv"
    [[ $(rc "m_${tag}_rv") == 0 ]] && ok || bad "$pre --members-of a login exits 0" "$(head -c 300 "$OUT/m_${tag}_rv.err")"
    csv=$(newest "m_${tag}_rv" csv); txt=$(newest "m_${tag}_rv" txt); html=$(newest "m_${tag}_rv" html)
    jqok "$pre a login: only belongs_to rows, member = the login" "$csv" 'length > 0 and all(.[]; .direction=="belongs_to" and .member=="rv_login" and .member_type=="login" and .can_login=="yes")'
    jqok "$pre belongs to: direct and nested roles, once each" "$csv" '(map(.role) | sort) == (["rds_superuser","rv_g1","rv_g2","rv_su","rv_top"] | sort)'
    jqok "$pre belongs to: the direct one first, routes named" "$csv" '.[0].role=="rv_g1" and .[0].how_it_got_in=="direct" and any(.[]; .role=="rv_top" and .how_it_got_in=="via rv_g1 → rv_g2" and .membership_chain=="rv_login → rv_g1 → rv_g2 → rv_top")'
    jqok "$pre belongs to: admin option on the route" "$csv" 'any(.[]; .role=="rv_g2" and .admin_option=="yes") and any(.[]; .role=="rv_g1" and .admin_option=="no")'
    jqok "$pre belongs to: risky flags gained through a role" "$csv" 'any(.[]; .role=="rv_su" and .risky_flags=="SUPERUSER (by SET ROLE rv_su)") and any(.[]; .role=="rv_top" and .risky_flags=="CREATEROLE (by SET ROLE rv_top)") and any(.[]; .role=="rds_superuser" and .risky_flags=="rds_superuser (full access)") and any(.[]; .role=="rv_g1" and .risky_flags=="")'
    jqok "$pre belongs to: inherit and SET ROLE yes on a plain chain" "$csv" 'all(.[]; .inherits_without_set_role=="yes" and .set_role=="yes")'
    grep -q '^Roles rv_login belongs to$' "$txt" && grep -q 'RISKY, GAINED THROUGH IT' "$txt" && grep -q '^Role:        rv_login (login)$' "$txt" && ok || bad "$pre the text report lists the roles a login belongs to"
    grep -q 'belongs to 5 roles (1 direct, 4 only through other roles; 3 risky)' "$txt" && ok || bad "$pre the text totals count the roles it belongs to" "$(grep '^Totals' "$txt")"
    grep -q '<h2 id="belongs">Roles rv_login belongs to' "$html" && ok || bad "$pre the HTML page has the belongs-to table"
    run "m_${tag}_rvg" --server "$srv" --db orders --members-of rv_g1 -o "$OUT/m_${tag}_rvg"
    csv=$(newest "m_${tag}_rvg" csv); txt=$(newest "m_${tag}_rvg" txt)
    jqok "$pre a role in the middle: members and belongs_to rows" "$csv" 'any(.[]; .direction=="members" and .role=="rv_g1" and .member=="rv_login") and any(.[]; .direction=="belongs_to" and .member=="rv_g1" and .role=="rv_g2" and .admin_option=="yes")'
    grep -q '^Roles rv_g1 belongs to$' "$txt" && grep -q '^Members of rv_g1$' "$txt" && ok || bad "$pre the text report shows both lists"
    jqok "$pre a member that does not inherit is still listed" "$csv" 'any(.[]; .direction=="members" and .member=="rv_noinh" and .inherits_without_set_role=="no")'
    run "m_${tag}_rvn" --server "$srv" --db orders --members-of rv_noinh -o "$OUT/m_${tag}_rvn"
    jqok "$pre no INHERIT: the route says so, SET ROLE still gets SUPERUSER" "$(newest "m_${tag}_rvn" csv)" 'any(.[]; .role=="rv_g1" and .inherits_without_set_role=="no" and (.how_it_got_in|test("no INHERIT"))) and any(.[]; .role=="rv_su" and .risky_flags=="SUPERUSER (by SET ROLE rv_su)")'
    if (( major >= 16 )); then
        run "m_${tag}_rvs" --server "$srv" --db orders --members-of rv_noset -o "$OUT/m_${tag}_rvs"
        jqok "$pre PG16+: no SET: SET ROLE no, no SUPERUSER or CREATEROLE flag, full access still flagged (inherited)" "$(newest "m_${tag}_rvs" csv)" 'any(.[]; .role=="rv_g1" and .set_role=="no" and (.how_it_got_in|test("no SET"))) and any(.[]; .role=="rv_su" and .risky_flags=="") and any(.[]; .role=="rv_top" and .risky_flags=="") and any(.[]; .role=="rds_superuser" and .risky_flags=="rds_superuser (full access)")'
    fi
    # one server only; one view at a time; unknown role
    run "m_${tag}_nr" --server "$srv" --db orders --members-of no_such_role_xyz; [[ $(rc "m_${tag}_nr") == 1 ]] && grep -q 'does not exist' "$OUT/m_${tag}_nr.err" && ok || bad "$pre an unknown role exits 1"
    run "m_${tag}_both" --server "$srv" --db orders --members-of mt_target --role mt_direct; [[ $(rc "m_${tag}_both") == 1 ]] && ok || bad "$pre --members-of with --role exits 1"
    run "m_${tag}_obj" --server "$srv" --db orders --members-of mt_target --object public; [[ $(rc "m_${tag}_obj") == 1 ]] && ok || bad "$pre --members-of with --object exits 1"
    run "m_${tag}_emp" --server "$srv" --db orders --members-of ""; [[ $(rc "m_${tag}_emp") == 1 ]] && ok || bad "$pre an empty --members-of exits 1"
    printf '%s\n%s\n' "$SRV_A" "$SRV_B" >"$T/m_${tag}_two.txt"
    run "m_${tag}_multi" --servers-file "$T/m_${tag}_two.txt" --all-dbs --members-of mt_target; [[ $(rc "m_${tag}_multi") == 1 ]] && grep -q 'one server at a time' "$OUT/m_${tag}_multi.err" && ok || bad "$pre --members-of with a servers file exits 1 with a clear message"
    # the members runs stay read-only: no statement was refused by the read-only transaction
    ! grep -q 'cannot execute .* in a read-only transaction' "$T/server_$tag.log" && ok || bad "$pre no statement was refused by the read-only transaction"
    pkill -f "pg_sleep(280)" 2>/dev/null || true
}
members_suite a "$SRV_A" "$PORT_A" "$MAJOR_A" "$PW_A" "$T/sock_a"
members_suite b "$SRV_B" "$PORT_B" "$MAJOR_B" "$PW_B" "$T/sock_b"
# bad settings
conf_with badrisky risky_attributes=superuserx
run c_badrisky --conf "$T/badrisky.conf" --check-conf; [[ $(rc c_badrisky) == 2 ]] && grep -q 'risky_attributes' "$OUT/c_badrisky.err" && ok || bad "an unknown risky_attributes value exits 2" "rc=$(rc c_badrisky)"
conf_with goodrisky 'risky_attributes=CreateRole, bypassrls'
run c_goodrisky --conf "$T/goodrisky.conf" --check-conf; [[ $(rc c_goodrisky) == 0 ]] && ok || bad "risky_attributes accepts any case and several values" "$(head -c 200 "$OUT/c_goodrisky.err")"
grep -v '^risky_attributes' "$CONF" >"$T/norisky.conf"
run c_norisky --conf "$T/norisky.conf" --check-conf; [[ $(rc c_norisky) == 2 ]] && ok || bad "a settings file without risky_attributes exits 2 (every setting must be in the file)"

echo "== optional: the HTML in a real browser"
PYPW=${PYTHON_PLAYWRIGHT:-python3}
if "$PYPW" -c 'import playwright' 2>/dev/null && [[ -x "${CHROME:-/usr/bin/google-chrome}" ]]; then
    if CHROME=${CHROME:-/usr/bin/google-chrome} "$PYPW" "$ROOT/tests/html_check.py" "$HTML_A" >"$OUT/html_check.out" 2>&1; then ok; else bad "HTML filters work in a browser" "$(tail -n 5 "$OUT/html_check.out")"; fi
else
    echo "   skipped (set PYTHON_PLAYWRIGHT=python-with-playwright and CHROME=/path/to/chrome)"
fi

echo
echo "PostgreSQL A=$VER_A (port $PORT_A), B=$VER_B (port $PORT_B)"
echo "RESULT: $PASS passed, $FAIL failed"
if [[ -n "${KEEP:-}" ]]; then echo "servers kept in $T (KEEP=1); outputs in $OUT"; fi
[[ $FAIL == 0 ]]
