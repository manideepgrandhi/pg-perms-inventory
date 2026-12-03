#!/usr/bin/env bash
# pg_perms_inventory.sh - read-only permissions inventory for PostgreSQL and Aurora PostgreSQL.
#
#   ./pg_perms_inventory.sh --server HOST[:PORT] --db NAME     inventory of one database (server level runs once)
#   ./pg_perms_inventory.sh --server HOST[:PORT] --all-dbs     every database on the server (skips skip_databases)
#
# One row per privilege for every role, whether or not it can log in. Levels:
#   SERVER   role attributes, memberships (admin / inherit / set), predefined roles such as rds_superuser,
#            per-role settings (secret-looking values masked), tablespace privileges, parameter privileges (PostgreSQL 15+)
#   DATABASE owner, CONNECT / CREATE / TEMP, PUBLIC grants, and who has full access; plus the database list with
#            status "checked" or "not checked" (no CONNECT, or the connection was refused)
#   SCHEMA   owner, USAGE / CREATE, PUBLIC (schema_include / schema_exclude pick the schemas)
#   OBJECT   tables, views, materialized views, sequences, functions, procedures, types and domains, languages,
#            column-level grants, row-level security policies; same privileges on every table of a schema = one row
#   DEFAULT  default privileges (ALTER DEFAULT PRIVILEGES): per creating role, schema or global, object type
#   FDW      foreign data wrappers, foreign servers, user mappings (passwords masked), foreign tables and their server
# Column, trigger, rule and large-object detail is not covered.
# Privileges of the same role on the same object through the same access path (direct, a group chain such as
# app_user -> app_rw -> app_owner, or PUBLIC) are comma-joined on one row.
# Output: Excel-safe CSV, one HTML page and one text report (settings: output_formats), full paths printed at the end.
# Views of the same inventory:
#   --role NAME      only the rows of that role: its own and the ones it inherits (all levels)
#   --object SPEC    reverse lookup: every role that can reach a schema or an object and how (SPEC: DB.SCHEMA.OBJECT, SCHEMA.OBJECT or SCHEMA)
#
# Read-only: every query runs in a BEGIN READ ONLY transaction with the statement_timeout from the settings file,
# reads system catalogs only, and installs nothing on the server.
# Every setting lives in pg_perms_inventory.conf (next to this script, or --conf FILE). There are no built-in values.
# Needs: bash 4.4+, psql, jq 1.6+; the AWS CLI only with auth = iam.
#
# Exit codes: 0 ok, 1 usage error (also an unknown role, database, schema or object), 2 settings file problem,
#             3 cannot connect or query, 4 cannot write output,
#             5 reports written, but some databases could not be checked (listed as "not checked").
set -uo pipefail
set -f   # no file name expansion anywhere: patterns such as pg_* and rds* always stay literal

SCRIPT_VERSION="0.1.0"
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
LIBDIR="$SCRIPT_DIR/lib"
umask 077

# ---------------------------------------------------------------------------- messages
log_info() { printf '%s [INFO] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >&2; }
log_warn() { printf '%s [WARN] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >&2; }
die() { local code=$1; shift; printf 'pg_perms_inventory.sh: %s\n' "$*" >&2; exit "$code"; }

usage() {
    cat <<USAGE
pg_perms_inventory.sh $SCRIPT_VERSION - read-only permissions inventory for PostgreSQL / Aurora PostgreSQL

Usage:
  pg_perms_inventory.sh --server HOST[:PORT] --db NAME [options]
  pg_perms_inventory.sh --server HOST[:PORT] --all-dbs [options]

What to inventory (--server needs --db or --all-dbs):
  -s, --server HOST[:PORT] Server host name (cluster endpoint), HOST:PORT, [IPv6]:PORT, or a socket folder starting with /
  -d, --db NAME            Inventory this one database (server-level rows are always included)
  -a, --all-dbs            Inventory every database on the server except skip_databases

Views (the same inventory, filtered; the file names say which view):
      --role NAME          Only the rows of this role: its own and inherited ones, at every level
      --with-public        With --role: also the PUBLIC rows (what every role gets)
      --object SPEC        Every role that can reach a schema or an object, and how (direct, group chain, PUBLIC, owner,
                           superuser, predefined role, with column and row-security notes).
                           SPEC is DB.SCHEMA.OBJECT, SCHEMA.OBJECT or SCHEMA; quote a name that holds a dot: '"my.schema".orders'.
                           With DB in SPEC, --db / --all-dbs are not needed.

Settings (each overrides the value in pg_perms_inventory.conf for this run):
  -c, --conf FILE          Settings file                     [default: pg_perms_inventory.conf next to the script]
      --port N             Server port (default_port); HOST:PORT in --server takes the place of this
  -u, --user NAME          Login role used for the inventory (login)
      --sslmode MODE       disable, allow, prefer, require, verify-ca or verify-full
      --auth pgpass|iam    Password from .pgpass / PGPASSWORD, or an IAM token (aws rds generate-db-auth-token)
      --aws-profile NAME   AWS CLI profile for the IAM token
      --aws-region NAME    Region for the IAM token
  -o, --output-dir DIR     Folder for the reports
      --formats LIST       csv, html, txt (comma-separated)

Other:
      --check-conf         Validate the settings and show the values in effect, then stop (no connection)
  -V, --version            Show the version
  -h, --help               Show this help

The server's port comes from --server HOST:PORT, else --port, else default_port. The IAM token and the .pgpass lookup use that port.
The password is never given on the command line: put it in ~/.pgpass (chmod 600), export PGPASSWORD, or use auth = iam.
Audit login: CONNECT on the databases you want checked; see the README (Audit login).
USAGE
}

# ---------------------------------------------------------------------------- settings
# Every key must be in the conf file. ALLOWED lists them in the order they are shown by --check-conf.
ALLOWED=(default_port login maintenance_db sslmode connect_timeout statement_timeout auth aws_profile aws_region
    skip_databases role_include role_exclude full_access_roles owners_once
    schema_include schema_exclude collapse_same_schema collapse_names_max mask_patterns
    output_dir output_prefix output_formats servers_file email alert_emails alert_from mail_command)
# These may be empty; every other key needs a value.
MAY_BE_EMPTY=(aws_profile aws_region role_exclude full_access_roles schema_exclude servers_file alert_emails alert_from mail_command)
declare -A CONF=()
declare -A CLI_SET=()

in_list() { local x=$1; shift; local i; for i in "$@"; do [[ "$i" == "$x" ]] && return 0; done; return 1; }
trim() { local s=$1; s="${s#"${s%%[![:space:]]*}"}"; s="${s%"${s##*[![:space:]]}"}"; printf '%s' "$s"; }

# load_conf FILE: read key = value lines as text (never sourced). Unknown, duplicate or malformed lines stop the run.
load_conf() {
    local f=$1 line n=0 key val
    [[ -r "$f" ]] || die 2 "settings file not found or not readable: $f (use --conf FILE)"
    local -A seen=()
    while IFS= read -r line || [[ -n "$line" ]]; do
        n=$((n + 1))
        line=${line%$'\r'}
        [[ "$line" =~ ^[[:space:]]*(#.*)?$ ]] && continue
        if [[ "$line" =~ ^[[:space:]]*([a-z_]+)[[:space:]]*=(.*)$ ]]; then
            key=${BASH_REMATCH[1]}; val=${BASH_REMATCH[2]}
        else
            die 2 "$f line $n: expected 'key = value', found: $line"
        fi
        val=$(trim "$val")
        [[ "$val" == \#* ]] && val=""
        val=${val%%[[:space:]]\#*}
        val=$(trim "$val")
        in_list "$key" "${ALLOWED[@]}" || die 2 "$f line $n: unknown setting '$key'"
        [[ -z "${seen[$key]:-}" ]] || die 2 "$f line $n: '$key' appears twice"
        seen[$key]=1
        CONF[$key]=$val
    done <"$f"
    for key in "${ALLOWED[@]}"; do
        [[ -n "${seen[$key]:-}" ]] || die 2 "$f: missing setting '$key' (every setting must be in the file)"
    done
}

# apply_cli: command-line values replace conf values for this run.
apply_cli() { local k; for k in "${!CLI_SET[@]}"; do CONF[$k]=${CLI_SET[$k]}; done; }

is_port() { [[ "$1" =~ ^[0-9]+$ ]] && (( $1 >= 1 && $1 <= 65535 )); }
need_int() {   # need_int KEY MIN MAX
    local v=${CONF[$1]}
    if [[ ! "$v" =~ ^[0-9]+$ ]] || (( v < $2 || v > $3 )); then die 2 "setting $1 = '$v': must be a whole number from $2 to $3"; fi
}
need_one_of() { local key=$1; shift; in_list "${CONF[$key]}" "$@" || die 2 "setting $key = '${CONF[$key]}': allowed values are $*"; }

# list_words "a, b,c": one trimmed item per line. Read with read -a so * and ? stay literal (no file name expansion).
list_words() { local -a items=(); local x; IFS=, read -r -a items <<<"$1"; for x in "${items[@]}"; do x=$(trim "$x"); [[ -n "$x" ]] && printf '%s\n' "$x"; done; return 0; }
list_json() { list_words "$1" | jq -R . | jq -sc .; }

validate_conf() {
    local k
    for k in "${ALLOWED[@]}"; do
        [[ -n "${CONF[$k]}" ]] || in_list "$k" "${MAY_BE_EMPTY[@]}" || die 2 "setting $k must not be empty"
    done
    need_int default_port 1 65535
    need_int connect_timeout 1 86400
    need_int collapse_names_max 1 100000
    if [[ ! "${CONF[statement_timeout]}" =~ ^([0-9]+)(ms|s|min)?$ ]] || (( BASH_REMATCH[1] < 1 )); then
        die 2 "setting statement_timeout = '${CONF[statement_timeout]}': use a whole number from 1 with an optional unit ms, s or min (example: 30s)"
    fi
    need_one_of sslmode disable allow prefer require verify-ca verify-full
    need_one_of auth pgpass iam
    need_one_of owners_once yes no
    need_one_of collapse_same_schema yes no
    need_one_of email yes no
    [[ "${CONF[email]}" == no ]] || die 2 "setting email = yes: e-mail support is not available in this release (keep email = no)"
    [[ "${CONF[output_prefix]}" =~ ^[A-Za-z0-9._-]+$ ]] || die 2 "setting output_prefix = '${CONF[output_prefix]}': use letters, digits, dot, underscore and hyphen"
    local f n=0
    while IFS= read -r f; do
        in_list "$f" csv html txt || die 2 "setting output_formats: '$f' is not a format (csv, html, txt)"
        n=$((n + 1))
    done < <(list_words "${CONF[output_formats]}")
    (( n > 0 )) || die 2 "setting output_formats must name at least one of csv, html, txt"
    [[ -n "$(list_words "${CONF[role_include]}")" ]] || die 2 "setting role_include must hold at least one pattern (use * for every role)"
    [[ -n "$(list_words "${CONF[mask_patterns]}")" ]] || die 2 "setting mask_patterns must hold at least one pattern"
    if [[ "${CONF[auth]}" == iam ]]; then
        in_list "${CONF[sslmode]}" require verify-ca verify-full || die 2 "auth = iam needs sslmode = require, verify-ca or verify-full (found ${CONF[sslmode]})"
    fi
}

# ---------------------------------------------------------------------------- arguments
SERVER=""; DB=""; ALL_DBS=0; CONF_FILE=""; CHECK_CONF=0
ROLE=""; WITH_PUBLIC=0; OBJECT_SPEC=""; OBJ_DB=""; OBJ_SCHEMA=""; OBJ_NAME=""
parse_args() {
    while (( $# )); do
        case $1 in
            -s|--server)       [[ $# -ge 2 ]] || die 1 "$1 needs a value"; SERVER=$2; shift 2 ;;
            -d|--db)           [[ $# -ge 2 ]] || die 1 "$1 needs a value"; DB=$2; shift 2 ;;
            -a|--all-dbs)      ALL_DBS=1; shift ;;
            -c|--conf)         [[ $# -ge 2 ]] || die 1 "$1 needs a value"; CONF_FILE=$2; shift 2 ;;
            --port)            [[ $# -ge 2 ]] || die 1 "$1 needs a value"; CLI_SET[default_port]=$2; shift 2 ;;
            -u|--user)         [[ $# -ge 2 ]] || die 1 "$1 needs a value"; CLI_SET[login]=$2; shift 2 ;;
            --sslmode)         [[ $# -ge 2 ]] || die 1 "$1 needs a value"; CLI_SET[sslmode]=$2; shift 2 ;;
            --auth)            [[ $# -ge 2 ]] || die 1 "$1 needs a value"; CLI_SET[auth]=$2; shift 2 ;;
            --aws-profile)     [[ $# -ge 2 ]] || die 1 "$1 needs a value"; CLI_SET[aws_profile]=$2; shift 2 ;;
            --aws-region)      [[ $# -ge 2 ]] || die 1 "$1 needs a value"; CLI_SET[aws_region]=$2; shift 2 ;;
            -o|--output-dir)   [[ $# -ge 2 ]] || die 1 "$1 needs a value"; CLI_SET[output_dir]=$2; shift 2 ;;
            --formats)         [[ $# -ge 2 ]] || die 1 "$1 needs a value"; CLI_SET[output_formats]=$2; shift 2 ;;
            --role)            [[ $# -ge 2 ]] || die 1 "$1 needs a value"; ROLE=$2; [[ -n "$ROLE" ]] || die 1 "--role must not be empty"; shift 2 ;;
            --with-public)     WITH_PUBLIC=1; shift ;;
            --object)          [[ $# -ge 2 ]] || die 1 "$1 needs a value"; OBJECT_SPEC=$2; shift 2 ;;
            --check-conf)      CHECK_CONF=1; shift ;;
            -V|--version)      echo "pg_perms_inventory.sh $SCRIPT_VERSION"; exit 0 ;;
            -h|--help)         usage; exit 0 ;;
            --password|--pass|--pwd|-W) die 1 "the password is never given on the command line: use ~/.pgpass, PGPASSWORD, or auth = iam" ;;
            *)                 die 1 "unknown option: $1 (see --help)" ;;
        esac
    done
    (( ALL_DBS )) && [[ -n "$DB" ]] && die 1 "use --db NAME or --all-dbs, not both"
    (( WITH_PUBLIC )) && [[ -z "$ROLE" ]] && die 1 "--with-public only makes sense with --role NAME"
    return 0
}

# parse_object SPEC: DB.SCHEMA.OBJECT, SCHEMA.OBJECT or SCHEMA into OBJ_DB, OBJ_SCHEMA, OBJ_NAME. A part may be "double quoted" to hold a dot.
parse_object() {
    local s=$1 ch cur="" q=0 i n
    local -a parts=()
    for (( i = 0; i < ${#s}; i++ )); do
        ch=${s:i:1}
        if [[ "$ch" == '"' ]]; then q=$(( 1 - q ))
        elif [[ "$ch" == . && $q -eq 0 ]]; then parts+=("$cur"); cur=""
        else cur+=$ch; fi
    done
    (( q == 0 )) || die 1 "--object '$s': a double quote is not closed"
    parts+=("$cur")
    n=${#parts[@]}
    for ch in "${parts[@]}"; do [[ -n "$ch" ]] || die 1 "--object '$s': a part between the dots is empty (use DB.SCHEMA.OBJECT, SCHEMA.OBJECT or SCHEMA)"; done
    case $n in
        1) OBJ_SCHEMA=${parts[0]} ;;
        2) OBJ_SCHEMA=${parts[0]}; OBJ_NAME=${parts[1]} ;;
        3) OBJ_DB=${parts[0]}; OBJ_SCHEMA=${parts[1]}; OBJ_NAME=${parts[2]} ;;
        *) die 1 "--object '$s': too many parts (use DB.SCHEMA.OBJECT, SCHEMA.OBJECT or SCHEMA; quote a name that holds a dot)" ;;
    esac
}

# split_server VALUE: sets HOST and (when the value carries one) SERVER_PORT. Accepts HOST, HOST:PORT, [IPv6], [IPv6]:PORT,
# a bare IPv6 address (several colons, no brackets: no port) and a socket folder starting with /.
HOST=""; SERVER_PORT=""; PORT=""; PORT_SRC=""
split_server() {
    local s=$1
    SERVER_PORT=""
    if [[ "$s" == /* ]]; then HOST=$s
    elif [[ "$s" =~ ^\[([^]]+)\]:([0-9]+)$ ]]; then HOST=${BASH_REMATCH[1]}; SERVER_PORT=${BASH_REMATCH[2]}
    elif [[ "$s" =~ ^\[([^]]+)\]$ ]]; then HOST=${BASH_REMATCH[1]}
    elif [[ "$s" =~ ^([^:]+):([0-9]+)$ ]]; then HOST=${BASH_REMATCH[1]}; SERVER_PORT=${BASH_REMATCH[2]}
    elif [[ "$s" == *:*:* ]]; then HOST=$s
    elif [[ "$s" == *:* ]]; then die 1 "--server '$s': the part after the colon must be a port number (HOST:PORT)"
    else HOST=$s; fi
    [[ -n "$HOST" ]] || die 1 "--server must not be empty"
}

# resolve_port: HOST:PORT in --server, else --port, else default_port. A --port that disagrees with HOST:PORT is refused.
resolve_port() {
    if [[ -n "$SERVER_PORT" ]]; then
        is_port "$SERVER_PORT" || die 1 "--server port '$SERVER_PORT': must be a whole number from 1 to 65535"
        if [[ -n "${CLI_SET[default_port]:-}" && "${CLI_SET[default_port]}" != "$SERVER_PORT" ]]; then
            die 1 "--server says port $SERVER_PORT but --port says ${CLI_SET[default_port]}: give the port once"
        fi
        PORT=$SERVER_PORT; PORT_SRC="--server HOST:PORT"
    elif [[ -n "${CLI_SET[default_port]:-}" ]]; then
        PORT=${CONF[default_port]}; PORT_SRC="--port"
    else
        PORT=${CONF[default_port]}; PORT_SRC="default_port (settings file)"
    fi
}

show_conf() {   # the values in effect, with where each came from
    local k src
    echo "Settings file: $CONF_FILE"
    echo "Settings in effect (name, value, source: conf = the settings file, CLI = command line):"
    for k in "${ALLOWED[@]}"; do
        src=conf; [[ -n "${CLI_SET[$k]+x}" ]] && src=CLI
        printf '  %-24s %-40s %s\n' "$k" "${CONF[$k]:-(empty)}" "$src"
    done
    if [[ -n "$HOST" ]]; then echo "Server: $HOST  port $PORT  (from $PORT_SRC)"; fi
}

# ---------------------------------------------------------------------------- connection
TMP=""
# shellcheck disable=SC2329  # called through the EXIT trap
cleanup() { if [[ -n "$TMP" && -d "$TMP" ]]; then rm -rf -- "$TMP"; fi; }
trap cleanup EXIT
IAM_TOKEN=""
SQL_ERR=""

# iam_region: the region for the token: aws_region, else the Aurora host name, else AWS_REGION / AWS_DEFAULT_REGION.
iam_region() {
    local region=${CONF[aws_region]}
    if [[ -z "$region" && "$HOST" =~ \.([a-z]{2}(-[a-z]+)+-[0-9])\.rds\.amazonaws\.com(\.cn)?$ ]]; then region=${BASH_REMATCH[1]}; fi
    region=${region:-${AWS_REGION:-${AWS_DEFAULT_REGION:-}}}
    [[ -n "$region" ]] || die 2 "auth = iam: cannot work out the region from the server name; set aws_region in the settings file"
    printf '%s' "$region"
}

# iam_token REGION: print a short-lived password for the login, made for THIS server and port.
# The token is only ever passed to psql through PGPASSWORD.
iam_token() {
    command -v aws >/dev/null 2>&1 || die 3 "auth = iam needs the AWS CLI (aws) on the PATH"
    local region=$1
    local args=(rds generate-db-auth-token --hostname "$HOST" --port "$PORT" --username "${CONF[login]}" --region "$region")
    [[ -n "${CONF[aws_profile]}" ]] && args+=(--profile "${CONF[aws_profile]}")
    local tok
    tok=$(aws "${args[@]}" 2>"$TMP/aws.err") || die 3 "could not get an IAM token: $(head -n1 "$TMP/aws.err")"
    [[ -n "$tok" ]] || die 3 "the AWS CLI returned an empty IAM token"
    printf '%s' "$tok"
}

# run_sql DB SQLFILE OUTFILE [PSQL ARGS...]: run a SQL file in DB, its single output line to OUTFILE. Returns 0, or 1 with $SQL_ERR set.
# Connection details travel in PG* variables, never on the command line. The session is read-only before any query runs.
run_sql() {
    local db=$1 sqlfile=$2 out=$3 rc
    shift 3
    local -a env=(PGHOST="$HOST" PGPORT="$PORT" PGUSER="${CONF[login]}" PGDATABASE="$db" PGSSLMODE="${CONF[sslmode]}"
        PGCONNECT_TIMEOUT="${CONF[connect_timeout]}" PGAPPNAME=pg_perms_inventory
        PGOPTIONS="-c default_transaction_read_only=on -c statement_timeout=${CONF[statement_timeout]}")
    [[ "${CONF[auth]}" == iam ]] && env+=(PGPASSWORD="$IAM_TOKEN")
    env "${env[@]}" psql -X -q -At -w -v ON_ERROR_STOP=1 -v "stmt_timeout=${CONF[statement_timeout]}" "$@" -f "$sqlfile" >"$out" 2>"$TMP/psql.err"
    rc=$?
    if (( rc != 0 )); then
        SQL_ERR=$(grep -m1 -E '^(psql: error|ERROR|FATAL)' "$TMP/psql.err" || head -n1 "$TMP/psql.err")
        SQL_ERR=${SQL_ERR:-psql failed (exit $rc)}
        return 1
    fi
}

# short_reason: the server's own words from a psql connection error ("... failed: FATAL:  permission denied for database ...").
short_reason() { local r=${1#*FATAL:}; r=${r#*ERROR:}; r=${r#psql: error: }; trim "$r"; }

# ---------------------------------------------------------------------------- main
main() {
    parse_args "$@"
    CONF_FILE=${CONF_FILE:-$SCRIPT_DIR/pg_perms_inventory.conf}
    (( BASH_VERSINFO[0] > 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] >= 4) )) || die 1 "bash 4.4 or newer is required"
    command -v jq >/dev/null 2>&1 || die 1 "jq is required (jq 1.6 or newer)"
    load_conf "$CONF_FILE"
    apply_cli
    validate_conf
    [[ -z "$OBJECT_SPEC" ]] || parse_object "$OBJECT_SPEC"
    [[ -z "$SERVER" ]] || { split_server "$SERVER"; resolve_port; }
    if (( CHECK_CONF )); then
        show_conf
        echo "The configuration is valid."
        exit 0
    fi
    [[ -n "$SERVER" ]] || die 1 "--server is required (see --help)"
    if [[ -n "$OBJ_DB" ]]; then
        [[ -z "$DB" || "$DB" == "$OBJ_DB" ]] || die 1 "--db $DB and --object $OBJECT_SPEC name different databases"
        (( ALL_DBS )) || DB=$OBJ_DB
    fi
    (( ALL_DBS )) || [[ -n "$DB" ]] || die 1 "give --db NAME or --all-dbs (see --help)"
    command -v psql >/dev/null 2>&1 || die 1 "psql is required"
    local skip_json; skip_json=$(list_json "${CONF[skip_databases]}")
    if [[ -n "$DB" ]] && jq -e --arg d "$DB" 'index($d) != null' <<<"$skip_json" >/dev/null; then
        die 1 "--db $DB is listed in skip_databases in the settings file"
    fi
    TMP=$(mktemp -d "${TMPDIR:-/tmp}/pg_perms_inventory.XXXXXX") || die 4 "cannot create a temporary folder"

    local auth_note="${CONF[auth]}"
    if [[ "${CONF[auth]}" == iam ]]; then
        IAM_TOKEN=$(iam_token "$(iam_region)") || exit $?
        auth_note="IAM token (aws rds generate-db-auth-token, port $PORT)"
    else
        auth_note=".pgpass / PGPASSWORD"
    fi
    log_info "server $HOST:$PORT (port from $PORT_SRC)"
    log_info "auth: $auth_note (user ${CONF[login]})"

    # ---- server-level facts: --db is tried first; a database that refuses us falls back to maintenance_db
    local facts_db=${DB:-${CONF[maintenance_db]}} facts_ok=0
    if run_sql "$facts_db" "$LIBDIR/facts.sql" "$TMP/facts.json"; then facts_ok=1
    elif [[ -n "$DB" && "$DB" != "${CONF[maintenance_db]}" ]]; then
        log_warn "cannot read the catalogs through database $DB ($(short_reason "$SQL_ERR")); trying ${CONF[maintenance_db]}"
        facts_db=${CONF[maintenance_db]}
        run_sql "$facts_db" "$LIBDIR/facts.sql" "$TMP/facts.json" && facts_ok=1
    fi
    (( facts_ok )) || die 3 "cannot read the catalogs of $HOST:$PORT (database $facts_db) as ${CONF[login]}: $SQL_ERR"
    jq -e 'type == "object" and has("roles") and has("databases")' "$TMP/facts.json" >/dev/null 2>&1 \
        || die 3 "unexpected answer from the server (not the inventory JSON)"
    local version_short
    version_short=$(jq -r '.version | (capture("^(?<v>PostgreSQL [0-9.]+)") | .v) // .' "$TMP/facts.json")
    log_info "connected: $version_short (read-only transaction, statement_timeout=$(jq -r '.statement_timeout' "$TMP/facts.json"))"
    [[ "$(jq -r '.read_only' "$TMP/facts.json")" == on ]] || die 3 "the session is not read-only; refusing to continue"

    if [[ -n "$ROLE" ]]; then
        jq -e --arg r "$ROLE" 'any(.roles[]; .name == $r)' "$TMP/facts.json" >/dev/null || die 1 "role $ROLE does not exist on $HOST:$PORT"
        jq -e -L "$LIBDIR" --arg r "$ROLE" --argjson inc "$(list_json "${CONF[role_include]}")" --argjson exc "$(list_json "${CONF[role_exclude]}")" \
            'include "common"; ($r | globmatch($inc; null)) and (($r | globmatch($exc; null)) | not)' "$TMP/facts.json" >/dev/null \
            || die 1 "role $ROLE is hidden by role_include / role_exclude in the settings file, so it is never listed"
    fi

    # ---- which databases
    local scope_json scope_label
    if [[ -n "$DB" ]]; then
        jq -e --arg d "$DB" 'any(.databases[]; .name == $d)' "$TMP/facts.json" >/dev/null || die 1 "database $DB does not exist on $HOST:$PORT"
        scope_json=$(jq -nc --arg d "$DB" '[$d]')
        log_info "mode: --db $DB"
    else
        scope_json=$(jq -c --argjson skip "$skip_json" '[.databases[] | select(.name as $n | ($skip | index($n)) == null) | .name]' "$TMP/facts.json")
        log_info "mode: --all-dbs"
    fi
    scope_label=$(jq -r 'if length == 1 then "database " + .[0] else "all databases (" + join(", ") + ")" end' <<<"$scope_json")

    # ---- can the login connect to each database? Then read its schemas, objects, default privileges and foreign data
    local schema_inc schema_exc
    schema_inc=$(list_json "${CONF[schema_include]}" | jq -c 'include "common"; map(glob2re)' -L "$LIBDIR")
    schema_exc=$(list_json "${CONF[schema_exclude]}" | jq -c 'include "common"; map(glob2re)' -L "$LIBDIR")
    local status='{}' name reason ok allow i=0 dbfiles=() dbnames=()
    while IFS= read -r name; do
        ok=true; reason=""
        allow=$(jq -r --arg n "$name" '.databases[] | select(.name == $n) | .allowconn' "$TMP/facts.json")
        if [[ "$allow" != true ]]; then ok=false; reason="the database does not allow connections (datallowconn is off)"
        elif ! run_sql "$name" "$LIBDIR/ping.sql" "$TMP/ping.out"; then ok=false; reason=$(short_reason "$SQL_ERR")
        else
            i=$((i + 1))
            run_sql "$name" "$LIBDIR/dbfacts.sql" "$TMP/db_$i.json" -v "schema_inc=$schema_inc" -v "schema_exc=$schema_exc" \
                || die 3 "connected to database $name, but could not read its objects as ${CONF[login]}: $SQL_ERR"
            jq -e 'type == "object" and has("schemas") and has("foreign_tables")' "$TMP/db_$i.json" >/dev/null 2>&1 \
                || die 3 "unexpected answer from the server for database $name (not the inventory JSON)"
            dbfiles+=("$TMP/db_$i.json"); dbnames+=("$name")
        fi
        status=$(jq -c --arg n "$name" --argjson ok "$ok" --arg r "$reason" '. + {($n): {checked: $ok, reason: $r}}' <<<"$status")
    done < <(jq -r '.[]' <<<"$scope_json")
    # one file: {database name: its facts}
    if (( ${#dbfiles[@]} > 0 )); then
        jq -n --argjson names "$(printf '%s\n' "${dbnames[@]}" | jq -R . | jq -sc .)" '[inputs] as $a | [range(0; $names | length)] | map({key: $names[.], value: $a[.]}) | from_entries' "${dbfiles[@]}" >"$TMP/dbfacts.json"
    else
        echo '{}' >"$TMP/dbfacts.json"
    fi
    local nc; nc=$(jq -r '[to_entries[] | select(.value.checked | not) | "\(.key) (\(.value.reason))"] | join("; ")' <<<"$status")
    log_info "databases: $(jq -r --argjson s "$status" '[.[] | select($s[.].checked)] | "\(length) checked (\(join(", ")))"' <<<"$scope_json"); not checked: ${nc:-none}"

    # ---- build the rows
    local collected utc stamp owners_once=false collapse=false
    collected=$(date '+%Y-%m-%d %H:%M:%S %Z'); utc=$(date -u '+%Y-%m-%d %H:%M:%S UTC'); stamp=$(date '+%Y%m%d_%H%M%S')
    [[ "${CONF[owners_once]}" == yes ]] && owners_once=true
    [[ "${CONF[collapse_same_schema]}" == yes ]] && collapse=true
    log_info "role filters: include ${CONF[role_include]}; exclude ${CONF[role_exclude]:-(none)}; full access roles: ${CONF[full_access_roles]:-(none)}; owners_once=${CONF[owners_once]}"
    log_info "schema filters: include ${CONF[schema_include]}; exclude ${CONF[schema_exclude]:-(none)}; collapse_same_schema=${CONF[collapse_same_schema]}"
    jq --argjson inc "$(list_json "${CONF[role_include]}")" --argjson exc "$(list_json "${CONF[role_exclude]}")" \
       --argjson full "$(list_json "${CONF[full_access_roles]}")" --argjson masks "$(list_json "${CONF[mask_patterns]}")" \
       --argjson scope "$scope_json" --argjson status "$status" --argjson owners_once "$owners_once" \
       --argjson collapse "$collapse" --argjson names_max "${CONF[collapse_names_max]}" --slurpfile dbf "$TMP/dbfacts.json" -L "$LIBDIR" \
       --arg role "$ROLE" --argjson with_public "$([[ $WITH_PUBLIC -eq 1 ]] && echo true || echo false)" \
       --argjson target "$([[ -z "$OBJECT_SPEC" ]] && echo null || jq -nc --arg d "$OBJ_DB" --arg s "$OBJ_SCHEMA" --arg n "$OBJ_NAME" '{db: (if $d == "" then null else $d end), schema: $s, name: (if $n == "" then null else $n end)}')" \
       --arg host "$HOST" --argjson port "$PORT" --arg collected "$collected" \
       -f "$LIBDIR/inventory.jq" "$TMP/facts.json" >"$TMP/bundle.json" 2>"$TMP/jq.err" \
       || die 3 "could not build the inventory: $(head -n1 "$TMP/jq.err")"
    if [[ -n "$OBJECT_SPEC" ]]; then
        local lk_err hint
        lk_err=$(jq -r '.lookup.error // empty' "$TMP/bundle.json")
        if [[ -n "$lk_err" ]]; then
            hint=$(jq -nr -L "$LIBDIR" --arg s "$OBJ_SCHEMA" --argjson inc "$schema_inc" --argjson exc "$schema_exc" \
                'include "common"; if any($exc[]; . as $re | $s | test($re)) then " (the settings file hides this schema: schema_exclude)" elif (any($inc[]; . as $re | $s | test($re)) | not) then " (the settings file does not list this schema: schema_include)" else "" end')
            die 1 "--object $OBJECT_SPEC: $lk_err$hint"
        fi
    fi
    local view_label="" view_tag=""
    if [[ -n "$OBJECT_SPEC" ]]; then
        view_label="reverse lookup of ${OBJ_DB:+$OBJ_DB.}$OBJ_SCHEMA${OBJ_NAME:+.$OBJ_NAME}: every role that can reach it and how"
        view_tag="object-${OBJ_DB:+$OBJ_DB-}$OBJ_SCHEMA${OBJ_NAME:+-$OBJ_NAME}"
    fi
    if [[ -n "$ROLE" ]]; then
        view_label=${view_label:+$view_label; }"role $ROLE only (its own and inherited rows$([[ $WITH_PUBLIC -eq 1 ]] && echo ', and PUBLIC'))"
        view_tag=${view_tag:+$view_tag-}"role-$ROLE"
    fi
    view_tag=${view_tag//[^A-Za-z0-9_-]/-}; view_tag=${view_tag:0:80}
    local info
    info=$(jq -nc --arg view "$view_label"  --arg v "$version_short" --arg utc "$utc" --arg scope "$scope_label" --arg ri "${CONF[role_include]}" \
        --arg re "${CONF[role_exclude]:-(none)}" --arg si "${CONF[schema_include]}" --arg se "${CONF[schema_exclude]:-(none)}" \
        '{view_label: $view, version_short: $v, generated_utc: $utc, scope_label: $scope, role_include: $ri, role_exclude: $re, schema_include: $si, schema_exclude: $se}')
    log_info "roles: $(jq -r '.summary | "\(.roles) (\(.logins) logins, \(.groups) group roles)"' "$TMP/bundle.json"); PUBLIC grants always included"
    log_info "rows: $(jq -r '.summary | "server \(.server_rows), database \(.database_rows), schema \(.schema_rows), object \(.object_rows), default \(.default_rows), fdw \(.fdw_rows)"' "$TMP/bundle.json"); total $(jq -r '.summary.rows' "$TMP/bundle.json") (need SET ROLE: $(jq -r '.summary.needs_set_role' "$TMP/bundle.json")); grouped by role, object and access path"

    # ---- write the files
    local outdir=${CONF[output_dir]} base short fmt
    mkdir -p -- "$outdir" || die 4 "cannot create the output folder $outdir"
    outdir=$(cd -- "$outdir" && pwd -P) || die 4 "cannot open the output folder ${CONF[output_dir]}"
    if [[ "$HOST" == /* ]]; then short=${HOST##*/}; elif [[ "$HOST" =~ ^[0-9.]+$ || "$HOST" == *:* ]]; then short=$HOST; else short=${HOST%%.*}; fi
    short=${short//[^A-Za-z0-9_-]/-}
    [[ "$PORT" == "${CONF[default_port]}" ]] || short="$short-$PORT"
    base="$outdir/${CONF[output_prefix]}_${short}${view_tag:+_$view_tag}_${stamp}"
    local -a written=()
    while IFS= read -r fmt; do
        case $fmt in
            csv)  { printf '\357\273\277'; jq -r -f "$LIBDIR/csv.jq" "$TMP/bundle.json"; } >"$base.csv" 2>"$TMP/out.err" || die 4 "cannot write $base.csv: $(head -n1 "$TMP/out.err")" ;;
            html) jq -r --argjson info "$info" --rawfile css "$LIBDIR/report.css" --rawfile js "$LIBDIR/report.js" -f "$LIBDIR/html.jq" "$TMP/bundle.json" >"$base.html" 2>"$TMP/out.err" || die 4 "cannot write $base.html: $(head -n1 "$TMP/out.err")" ;;
            txt)  jq -r --argjson info "$info" -f "$LIBDIR/txt.jq" "$TMP/bundle.json" >"$base.txt" 2>"$TMP/out.err" || die 4 "cannot write $base.txt: $(head -n1 "$TMP/out.err")" ;;
        esac
        written+=("$base.$fmt")
    done < <(list_words "${CONF[output_formats]}")
    printf 'Output (%d file%s):\n' "${#written[@]}" "$([[ ${#written[@]} -eq 1 ]] || echo s)"
    printf '  %s\n' "${written[@]}"
    if [[ "$(jq -r '.summary.not_checked' "$TMP/bundle.json")" != 0 ]]; then
        log_warn "some databases could not be checked: ${nc}"
        exit 5
    fi
    exit 0
}

main "$@"
