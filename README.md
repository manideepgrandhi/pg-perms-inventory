# pg-perms-inventory

`pg_perms_inventory.sh` is a **read-only** permissions inventory for PostgreSQL and Aurora / RDS PostgreSQL. It lists what each role can do, whether or not the role can log in, and writes an Excel-safe CSV, a self-contained HTML report and a text report. It prints the full path of every file it wrote.

**Version 0.1.0 (first release in progress): server, database, schema, object, default-privilege and foreign-data levels.** Group chains (`app_user → app_rw → app_owner`) are resolved for every level. Several servers in one run, e-mail and CI come in later pull requests.

![HTML report, light theme: database list, summary cards, filters and the privilege table](samples/report-light.png)

Dark theme, and the same page filtered to database `orders`, level `object` (the collapsed `all tables (3)` rows):

![HTML report, dark theme](samples/report-dark.png)
![HTML report filtered to the object level of one database](samples/report-light-objects.png)

Sample output from the test fixture (fake roles, including some with hostile names on purpose) is in [samples/](samples/): [`pg_perms_127-0-0-1-55432_20261203_121159`](samples/pg_perms_127-0-0-1-55432_20261203_121159.txt) (CSV, [HTML](samples/pg_perms_127-0-0-1-55432_20261203_121159.html) and TXT) and the text report from the second port, [`pg_perms_127-0-0-1-55433_20261203_121159.txt`](samples/pg_perms_127-0-0-1-55433_20261203_121159.txt). The screenshots above are [`report-light.png`](samples/report-light.png), [`report-dark.png`](samples/report-dark.png) and [`report-light-objects.png`](samples/report-light-objects.png). Commands with real output are in [EXAMPLES.md](EXAMPLES.md). What changed is in [CHANGELOG.md](CHANGELOG.md).

## What it lists (this release)

| Level | Rows |
|---|---|
| **Server** | One `ATTRIBUTES` row per role (login, superuser, createrole, createdb, replication, bypassrls, inherit, connection limit, valid until). Memberships with admin / inherit / set options (PostgreSQL 16 keeps them per grant; 14 and 15 use the member's INHERIT flag). Predefined roles (`pg_read_all_data`, ...) and `rds_superuser` memberships. Per-role settings (`ALTER ROLE ... SET`), with secret-looking values masked. Tablespace privileges. Parameter privileges (`GRANT SET ON PARAMETER`, PostgreSQL 15 and later). |
| **Database** | `CONNECT`, `CREATE` and `TEMP`, grouped on one row per role and access path. The owner is shown once. `PUBLIC` is shown. Superusers and members of `rds_superuser` are shown once as `ALL`. |
| **Schema** | Owner once, `USAGE` / `CREATE` grouped, `PUBLIC`, members of the owner role as `ALL` with their chain. `schema_include` / `schema_exclude` pick the schemas. On PostgreSQL 15+ the `public` schema (owned by `pg_database_owner`) is shown as owned by the database owner. |
| **Object** | Tables (and partitions), views, materialized views, sequences, functions and procedures (with their argument types), types and domains, procedural languages. **Column-level grants** (the `column` field). **Row-level security policies**: policy name, command, roles, permissive / restrictive, `USING` and `WITH CHECK`, and whether RLS is enabled and forced on the table. Objects that belong to an extension are left out. |
| **Default** | Default privileges (`ALTER DEFAULT PRIVILEGES`), one row per creating role, schema (or global), object type and grantee. A default that revokes the built-in PUBLIC privileges (for example `REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC`) is shown as `PUBLIC  NONE`. Group chains are not expanded: a default is a template for future objects. |
| **Foreign data** (`fdw`) | Foreign data wrappers (owner, `USAGE`), foreign servers (owner, `USAGE`, options), user mappings (remote user; the password and secret-looking options masked), foreign tables with the server and remote schema / table they point to. |

### Collapsing and owners

* **`collapse_same_schema = yes`**: when a role holds the same privileges (same grantable flag, grantor and access path) on **every** table of a schema, the rows become one: `all tables (N)`, with the table names in the notes (cut after `collapse_names_max` names). It works for each kind separately: tables, views, materialized views, sequences, functions, procedures, types, languages. A role that holds different privileges on different tables is listed table by table.
* **`owners_once = yes`**: the owner of the objects of a schema is shown once per schema (`all objects owned by app_owner (11)`, privilege `OWNER`, with the counts in the notes), together with the roles that reach the owner through memberships (privilege `ALL`, with the chain). The owner's own grants are not repeated on each object. Superusers and `rds_superuser` members are noted once on the database row, not repeated on schemas or objects. With `owners_once = no` those summary rows are left out and the owner's own grants are listed like any other grant.

### User mappings the login cannot read

PostgreSQL shows the options of a user mapping (remote user, password) only to the mapped role, to the server owner (for `PUBLIC` mappings) and to superusers. For any other audit login the row says `remote_user=hidden (needs owner or superuser)`. When the options can be read, the remote user is shown and the password is `********`: the `password` option is **always** masked, and so is every option whose name matches `mask_patterns`. The same masking applies to foreign server and wrapper options.

Every privilege is shown for **every way a role can hold it**: directly, `PUBLIC`, or through a group chain such as `app_user → app_rw → app_owner`. A chain that passes through a membership without `INHERIT` is marked **Effective = no**, and **Needs SET ROLE = yes** when the role may `SET ROLE` to that group. Privileges of one role on one object through one path are joined on one row (`CONNECT, TEMP`).

### Databases that cannot be checked

The database list always shows every database, with a status:

* **Checked**: the audit login connected to it.
* **Not checked**: no `CONNECT` for the audit login, connections switched off (`datallowconn` is off), or the connection was refused. The owner and `CONNECT` / `CREATE` / `TEMP` grants still come from the server-wide catalog, so those rows are in the report, tagged `NOT CHECKED` with the reason. Nothing deeper is listed for that database.

If any database is not checked the reports are still written and the exit code is **5**.

## Requirements

`bash` 4.4 or newer, `psql` and `jq` 1.6 or newer. The AWS CLI only with `auth = iam`. The script installs nothing and writes only the report files.

## Quick start

```bash
cp pg_perms_inventory.conf my.conf          # optional: the file next to the script is used by default
./pg_perms_inventory.sh --check-conf --server orders-prd.cluster-xxxx.us-east-1.rds.amazonaws.com --all-dbs
./pg_perms_inventory.sh --server orders-prd.cluster-xxxx.us-east-1.rds.amazonaws.com --db orders
./pg_perms_inventory.sh --server orders-prd.cluster-xxxx.us-east-1.rds.amazonaws.com --all-dbs
```

### Options

| Option | Meaning |
|---|---|
| `-s, --server HOST[:PORT]` | Server host (cluster endpoint), `HOST:PORT`, `[IPv6]:PORT`, or a socket folder starting with `/`. |
| `-d, --db NAME` / `-a, --all-dbs` | One database, or every database except `skip_databases`. Give one of the two. Server-level rows are always included. |
| `-c, --conf FILE` | Settings file (default: `pg_perms_inventory.conf` next to the script). |
| `--port N` | Port, instead of `default_port`. `--server HOST:PORT` wins over `default_port`; giving a different `--port` as well is an error. |
| `-u, --user`, `--sslmode`, `--auth`, `--aws-profile`, `--aws-region`, `-o, --output-dir`, `--formats` | Override the setting of the same name for one run. |
| `--check-conf` | Validate the settings, show the values in effect and where each came from, then stop. No connection is made. |
| `-V, --version`, `-h, --help` | |

The password is **never** accepted on the command line.

### Many ports and many servers

The port of a server comes from `--server HOST:PORT`, else `--port`, else `default_port`. It is used for the connection, for the `.pgpass` lookup and for the IAM token, so one `.pgpass` can serve many ports:

```bash
# ~/.pgpass  (chmod 600):  HOST:PORT:DATABASE:USER:PASSWORD
orders-prd.cluster-xxxx.us-east-1.rds.amazonaws.com:5432:*:secaudit_ro:password-for-5432
orders-prd.cluster-xxxx.us-east-1.rds.amazonaws.com:5433:*:secaudit_ro:password-for-5433
```

```bash
./pg_perms_inventory.sh --server orders-prd.cluster-xxxx.us-east-1.rds.amazonaws.com:5432 --all-dbs
./pg_perms_inventory.sh --server orders-prd.cluster-xxxx.us-east-1.rds.amazonaws.com:5433 --all-dbs
./pg_perms_inventory.sh --server billing-prd.cluster-yyyy.us-east-1.rds.amazonaws.com --port 5434 --db billing
```

Each server gets its own files, `pg_perms_HOST[-PORT]_YYYYMMDD_HHMMSS.EXT` (the port is added to the name when it is not `default_port`), and the CSV and HTML carry a `port` column. Several servers in one run (`servers_file`) are a later release.

Password sources, in the order libpq uses them: `PGPASSWORD`, then `.pgpass` (`PGPASSFILE`). With `auth = iam` the script asks the AWS CLI for a token with `aws rds generate-db-auth-token --hostname HOST --port PORT --username LOGIN --region REGION` for **that server's port**, and uses it as the password. The token is never printed. Use `sslmode` `require` or stronger with IAM.

## Audit login

Create one login for the inventory and give it nothing else.

```sql
CREATE ROLE secaudit_ro LOGIN PASSWORD '...';          -- or: GRANT rds_iam TO secaudit_ro;  (IAM)
GRANT pg_read_all_settings TO secaudit_ro;              -- recommended, see below
-- on every database you want checked:
GRANT CONNECT ON DATABASE orders TO secaudit_ro;
```

* **`CONNECT`** on each database you want checked. Without it the database is listed as **Not checked**. Schemas, objects, default privileges and foreign data are read through a connection to each database (a second, separate connection per database), with `SELECT`s on the system catalogs only; no `USAGE` on the schemas is needed. The server-level queries run in the `maintenance_db` (default `postgres`), so the login needs `CONNECT` there too (`PUBLIC` has it by default).
* **`pg_read_all_settings`**: recommended for the whole tool family (the sister tool `pg-security-audit` reads server settings with it) and for the settings checks planned for later releases. **This release does not need it**: the tests run the inventory as a plain login that is a member of nothing and get the same rows. If it is missing the script still runs, and says nothing about it.
* No superuser, no `rds_superuser`, no write privilege of any kind.

## Read-only guarantee

* Every query runs in one `BEGIN READ ONLY` transaction (it can change nothing, so the final `COMMIT` has nothing to commit); the session also starts with `default_transaction_read_only = on`.
* `statement_timeout` (setting) is set inside the transaction, so a slow server cannot hold the audit login for long.
* The script only runs `SELECT`s against the catalogs (`pg_roles`, `pg_auth_members`, `pg_database`, `pg_tablespace`, `pg_db_role_setting`, `pg_parameter_acl`, and per database `pg_namespace`, `pg_class`, `pg_attribute`, `pg_proc`, `pg_type`, `pg_language`, `pg_policy`, `pg_default_acl`, `pg_foreign_*`, `pg_user_mappings`). It never reads table data.
* The test suite reads the server log after a run and fails if the audit login ran anything but reads.
* Report files are created with mode `600`.

## Settings reference: `pg_perms_inventory.conf`

Every setting is in this one file and **every setting must be present**: the script has no built-in values. Lines starting with `##` are notes, the file is read as text and never run as a script, lists are comma-separated, and name patterns use `*` and `?` (case matters, except `mask_patterns`). Each setting has a note in the file. Check a file with `--check-conf`.

| Setting | Default | Meaning |
|---|---|---|
| `default_port` | `5432` | Port when neither `--server HOST:PORT` nor `--port` is given. |
| `login` | `secaudit_ro` | The audit login. |
| `maintenance_db` | `postgres` | Database for the server-level queries with `--all-dbs`. |
| `sslmode` | `require` | `disable`, `allow`, `prefer`, `require`, `verify-ca`, `verify-full` (IAM: `require` or stronger). |
| `connect_timeout` | `10` | Seconds. |
| `statement_timeout` | `30s` | Per query; whole number with optional `ms`, `s` or `min`. |
| `auth` | `pgpass` | `pgpass` (`.pgpass` / `PGPASSWORD`) or `iam`. |
| `aws_profile`, `aws_region` | empty | For `auth = iam`. Empty region: taken from the host name, then `AWS_REGION` / `AWS_DEFAULT_REGION`. |
| `skip_databases` | `rdsadmin,template0,template1` | Never listed, refused with `--db`. |
| `role_include` / `role_exclude` | `*` / `rds*,pg_*` | Roles shown as grantees. Memberships in an excluded group (for example `rds_superuser`) are still shown on the member. |
| `full_access_roles` | `rds_superuser` | Members have full access, like a superuser. Shown once per database. |
| `owners_once` | `yes` | `yes`: owner, superuser, full-access role members and members of the owner role are shown once as `ALL`. `no`: no `ALL` summary rows; the owner's own grants are listed like any other grant. |
| `schema_include` / `schema_exclude` | `*` / `pg_catalog,information_schema,pg_toast` | Schemas listed at the schema, object and default levels: matching the include list and not the exclude list. Temporary schemas are never listed. |
| `collapse_same_schema` | `yes` | One `all tables (N)` row when a role holds the same privileges on every table (view, sequence, ...) of a schema. |
| `collapse_names_max` | `25` | How many names the note of a collapsed row lists before `... and N more`. |
| `mask_patterns` | `*password*,*token*,*secret*,*key*` | A role setting, or a foreign wrapper / server / user-mapping option, whose name matches is shown as `********`. Case ignored. The user-mapping `password` option is always masked. |
| `output_dir` | `./reports` | Created when missing. |
| `output_prefix` | `pg_perms` | Start of every file name. |
| `output_formats` | `csv,html,txt` | Any of the three. |
| `servers_file` | empty | Reserved for several servers in one run. |
| `email`, `alert_emails`, `alert_from`, `mail_command` | `no`, empty | Reserved for e-mail. Keep `email = no`. |

## The reports

**CSV** (`.csv`): one row per role, object and access path. `level` is one of `server`, `database`, `schema`, `object`, `default`, `fdw`. Columns: `server, port, database, level, object_type, schema, object, column, grantee, role_can_login, privilege, grantable, granted_by, access_path, effective, needs_set_role, notes, collected_at`. It is **Excel-safe**: a value that starts with `=`, `+`, `-`, `@`, a tab or a carriage return, or that Excel would turn into a number or a date (`0123`, `1E5`, `2026-01-02`), is written as `="value"`, so Excel shows the text and never runs a formula. A UTF-8 byte-order mark is added so Excel shows the `→` in access paths correctly. There is no region or banner line above the header.

**HTML** (`.html`, one file, no external resources): the database list at the top with a status and a click-to-filter row for each database; summary cards; filters for Role, Level, Database and free text; Auto / Light / Dark theme; the server is shown as `host:port`. Names from the server are escaped.

**TXT** (`.txt`): the same content for a terminal or a ticket.

## Exit codes

| Code | Meaning |
|---|---|
| 0 | Done, every database was checked. |
| 1 | Usage error (options). |
| 2 | Problem in the settings file. |
| 3 | Cannot connect or query. |
| 4 | Cannot write the output. |
| 5 | Reports written, but some databases could not be checked (listed as **Not checked**). |

## Tests

```bash
tests/run_tests.sh                       # needs psql, jq, python3, openssl and PostgreSQL server binaries
PG_BINDIR=/usr/lib/postgresql/17/bin PG_BINDIR_B=/usr/lib/postgresql/14/bin tests/run_tests.sh   # two different versions
PYTHON_PLAYWRIGHT=/path/to/python CHROME=/usr/bin/google-chrome tests/run_tests.sh               # also drive the HTML in a browser
shellcheck pg_perms_inventory.sh tests/run_tests.sh
```

The suite starts **two throw-away servers on two ports** (default 55432 and 55433, `PG_PORT_A` / `PG_PORT_B`), each with its own password for the same login, SSL on and SCRAM, loads `tests/fixture.sql` (simulated `rdsadmin` / `rds_superuser`, group chains, a NOINHERIT member, databases that cannot be checked, secret-looking role settings, role names that try to break CSV and HTML, and in `orders` and `billing`: schemas, tables with the same and with different privileges, a column grant, functions, a procedure, types, row-level security policies, default privileges, a postgres_fdw server with user mappings that carry passwords, and a foreign table), and runs the script against both. It checks the CSV, HTML and TXT, masking, Excel-safety, the not-checked databases, the port-specific `.pgpass` and IAM token, that no `*` pattern is ever expanded by the shell (decoy files are in the working folder), that user-mapping options are hidden from a login that may not read them and masked for a superuser that may, and, from the server log, that the audit login only reads. Nothing outside a temporary folder is touched and nothing is installed. There is no CI yet.

## License

MIT.
