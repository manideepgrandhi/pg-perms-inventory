# pg-perms-inventory

`pg_perms_inventory.sh` is a **read-only** permissions inventory for PostgreSQL and Aurora / RDS PostgreSQL. It lists what each role can do, whether or not the role can log in, and writes an Excel-safe CSV, a self-contained HTML report and a text report. It prints the full path of every file it wrote.

**Version 1.1.0.** Role members in both directions (`--members-of`), a fast HTML report, and Git Bash on Windows support. Six levels (server, database, schema, object, default privileges, foreign data); effective access with group chains (`app_user → app_rw → app_owner`) resolved for every level, including NOINHERIT and the predefined data roles; `--role` and `--object` views; several servers in one run with a combined report; e-mail; CI.

![HTML report, light theme: database list, summary cards, filters and the privilege table](samples/report-light.png)

Dark theme, and the same page filtered to database `orders`, level `object` (the collapsed `all tables (3)` rows):

![HTML report, dark theme](samples/report-dark.png)
![HTML report filtered to the object level of one database](samples/report-light-objects.png)

The views: one role (`--role app_user`), who can reach one object (`--object orders.public.orders`), and the combined report of several servers with one that is unreachable:

![HTML report of one role](samples/report-role.png)
![HTML report: who can reach orders.public.orders](samples/report-object-lookup.png)
![HTML report: three servers, one unreachable](samples/report-multi-server.png)

Sample output from the test fixture (fake roles, including some with hostile names on purpose) is in [samples/](samples/): the `*_20261203_125758*` full inventory, the `--role` and `--object` views, the combined several-server report, the `--members-of app_read` view, and the screenshots (`report-members-of.png`, `report-members-expanded.png`, `report-light.png`, `report-dark.png`, `report-light-objects.png`, `report-role.png`, `report-object-lookup.png`, `report-multi-server.png`). Commands with real output are in [EXAMPLES.md](EXAMPLES.md). What changed in each release is in [CHANGELOG.md](CHANGELOG.md), and on the [What's new](https://manideepgrandhi.github.io/pg-perms-inventory/) page after this release is published.

## What it lists

| Level | Rows |
|---|---|
| **Server** | One `ATTRIBUTES` row per role (login, superuser, createrole, createdb, replication, bypassrls, inherit, connection limit, valid until). Memberships with admin / inherit / set options (PostgreSQL 16 keeps them per grant; 14 and 15 use the member's INHERIT flag). Predefined roles (`pg_read_all_data`, ...) and `rds_superuser` memberships. Per-role settings (`ALTER ROLE ... SET`), with secret-looking values masked. Tablespace privileges. Parameter privileges (`GRANT SET ON PARAMETER`, PostgreSQL 15 and later). |
| **Database** | `CONNECT`, `CREATE` and `TEMP`, grouped on one row per role and access path. The owner is shown once. `PUBLIC` is shown. Superusers and members of `rds_superuser` are shown once as `ALL`. |
| **Schema** | Owner once, `USAGE` / `CREATE` grouped, `PUBLIC`, members of the owner role as `ALL` with their chain. `schema_include` / `schema_exclude` pick the schemas. On PostgreSQL 15+ the `public` schema (owned by `pg_database_owner`) is shown as owned by the database owner. |
| **Object** | Tables (and partitions), views, materialized views, sequences, functions and procedures (with their argument types), types and domains, procedural languages. **Column-level grants** (the `column` field). **Row-level security policies**: policy name, command, roles, permissive / restrictive, `USING` and `WITH CHECK`, and whether RLS is enabled and forced on the table. Objects that belong to an extension are left out. |
| **Default** | Default privileges (`ALTER DEFAULT PRIVILEGES`), one row per creating role, schema (or global), object type and grantee. A default that revokes the built-in PUBLIC privileges (for example `REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC`) is shown as `PUBLIC  NONE`. Group chains are not expanded: a default is a template for future objects. |
| **Foreign data** (`fdw`) | Foreign data wrappers (owner, `USAGE`), foreign servers (owner, `USAGE`, options), user mappings (remote user; the password and secret-looking options masked), foreign tables with the server and remote schema / table they point to. |

### Effective access

Every privilege is shown for **every way a role can hold it**: directly, `PUBLIC`, or through a group chain such as `app_user → app_rw → app_owner`, one row per path. Two columns say what the path is worth:

* **Effective** (`yes` / `no`): the role holds the privilege without doing anything. Every hop of the chain must inherit. From PostgreSQL 16 inheritance is kept per membership (`GRANT g TO m WITH INHERIT FALSE`; a membership granted to a `NOINHERIT` role is created without it); before 16 it is the member's own `INHERIT` attribute, so a `NOINHERIT` role inherits nothing and a `NOINHERIT` group does not inherit its own groups.
* **Needs SET ROLE** (`yes` / `no`): not effective, but usable after `SET ROLE group`: every hop of the chain allows SET (always true before PostgreSQL 16; the `SET` option of each membership from 16).

This holds at every level: database, schema, objects, columns, row-level security, foreign data, default privileges (the roles that reach a default's grantee are who will hold the privilege on objects created later), and the **predefined data roles**: members of `pg_read_all_data` hold `SELECT` on every table, view and sequence and `USAGE` on every schema; members of `pg_write_all_data` hold `INSERT, UPDATE, DELETE` on them and `USAGE` on every schema. Those are listed once per checked database and member (`object_type` `predefined_role`, level `database`) with their chain; row-level security still applies to them. `rds_superuser` (and every role in `full_access_roles`) and superusers are listed once per database as `ALL`.

### Collapsing and owners

* **`collapse_same_schema = yes`**: when a role holds the same privileges (same grantable flag, grantor and access path) on **every** table of a schema, the rows become one: `all tables (N)`, with the table names in the notes (cut after `collapse_names_max` names). It works for each kind separately: tables, views, materialized views, sequences, functions, procedures, types, languages. A role that holds different privileges on different tables is listed table by table.
* **`owners_once = yes`**: the owner of the objects of a schema is shown once per schema (`all objects owned by app_owner (11)`, privilege `OWNER`, with the counts in the notes), together with the roles that reach the owner through memberships (privilege `ALL`, with the chain). The owner's own grants are not repeated on each object. Superusers and `rds_superuser` members are noted once on the database row, not repeated on schemas or objects. With `owners_once = no` those summary rows are left out and the owner's own grants are listed like any other grant.

### User mappings the login cannot read

PostgreSQL shows the options of a user mapping (remote user, password) only to the mapped role, to the server owner (for `PUBLIC` mappings) and to superusers. For any other audit login the row says `remote_user=hidden (needs owner or superuser)`. When the options can be read, the remote user is shown and the password is `********`: the `password` option is **always** masked, and so is every option whose name matches `mask_patterns`. The same masking applies to foreign server and wrapper options.

Privileges of one role on one object through one path are joined on one row (`CONNECT, TEMP`).

### Databases that cannot be checked

The database list always shows every database, with a status:

* **Checked**: the audit login connected to it.
* **Not checked**: no `CONNECT` for the audit login, connections switched off (`datallowconn` is off), or the connection was refused. The owner and `CONNECT` / `CREATE` / `TEMP` grants still come from the server-wide catalog, so those rows are in the report, tagged `NOT CHECKED` with the reason. Nothing deeper is listed for that database.

If any database is not checked the reports are still written and the exit code is **5**.

## Requirements

`bash` 4.4 or newer (Linux, or Git Bash on Windows: see below), `psql` and `jq` 1.6 or newer. The AWS CLI only with `auth = iam`. The test suite runs with jq 1.6, 1.7 and 1.8 and with psql 14, 17 and 18 (a newer `psql` than the server is fine). The lib folder (`lib/`) must stay next to the script, from the same download; the script may be started through a symbolic link. The script installs nothing and writes only the report files.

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
| `-d, --db NAME` / `-a, --all-dbs` | One database, or every database except `skip_databases`. Give one of the two (not needed when `--object` names the database). Server-level rows are always included. |
| `--servers-file FILE` | Several servers, instead of `--server` (see *Several servers*). |
| `--role NAME` / `--with-public` | Only that role's rows, own and inherited, at every level; with `--with-public` the PUBLIC rows too (see *Views*). |
| `--object SPEC` | Who can reach a schema or an object, and how (see *Views*). |
| `--members-of NAME` | Who is a member of a role, and every role it belongs to, directly or through other roles, with risky and stale flags (see *Role members*). One server only. |
| `--email` / `--no-email` | Send, or do not send, the summary by e-mail for this run (see *E-mail*). |
| `-c, --conf FILE` | Settings file (default: `pg_perms_inventory.conf` next to the script). |
| `--port N` | Port, instead of `default_port`. `--server HOST:PORT` wins over `default_port`; giving a different `--port` as well is an error. |
| `-u, --user`, `--sslmode`, `--auth`, `--aws-profile`, `--aws-region`, `-o, --output-dir`, `--formats` | Override the setting of the same name for one run. |
| `--password [VALUE]` | Password for this run. Without a value the script asks on the terminal (no echo). See *Password* below. |
| `--debug` | Keep the raw results of the run in a debug folder (see *Troubleshooting*). |
| `--check-conf` | Validate the settings, show the values in effect and where each came from, then stop. No connection is made. |
| `-V, --version`, `-h, --help` | |

### Password

The password comes from the first of these that is set:

1. `--password VALUE`, or `--password` alone to be asked for it (typed without echo; needs a terminal; an empty answer is an error).
2. `PGPASSWORD`.
3. `~/.pgpass` (`PGPASSFILE`) when `auth = pgpass`.
4. An IAM token when `auth = iam`.

The log line `auth: …` and `versions.txt` in the debug folder say **which** source was used, never the value. The password is never printed, never written to a report, a log or the debug folder, and it does not show in `bash -x`. Inside the script it is passed to `psql` through `PGPASSWORD` in the environment, not on the `psql` command line. One caveat: `--password VALUE` is visible to other users of the same machine in `ps` while the script runs, and ends up in your shell history. Prefer `--password` with no value (prompt), `PGPASSWORD`, or `.pgpass` on a shared jump box. `--pass`, `--pwd` and `-W` are not options and are refused.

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

Each server gets its own files, `pg_perms_HOST[-PORT]_YYYYMMDD_HHMMSS.EXT` (the port is added to the name when it is not `default_port`), and the CSV and HTML carry a `port` column.

### Several servers

List the servers in a file, one `HOST` or `HOST:PORT` per line (IPv6 as `[::1]:5432`); blank lines and `#` comments are allowed. Point to it with the `servers_file` setting or `--servers-file FILE` (a relative path is relative to the folder you run the script from; `--server` on the command line wins over the setting):

```
# servers.txt
orders-prd.cluster-xxxx.us-east-1.rds.amazonaws.com:5432
orders-prd.cluster-xxxx.us-east-1.rds.amazonaws.com:5433   # second cluster
billing-prd.cluster-yyyy.us-east-1.rds.amazonaws.com
```

```bash
./pg_perms_inventory.sh --servers-file servers.txt --all-dbs
```

Each server is read on its own (its own connection, `.pgpass` line or IAM token for its port) and gets its own reports, as for a single server. After that one **combined report** is written, `pg_perms_combined_YYYYMMDD_HHMMSS.EXT`: in the CSV the `server` and `port` columns tell the rows apart; the text and HTML reports show the server in front of each database name and add a **Servers** section (read, or not). A server that cannot be read (unreachable, login refused, or the `--db`, `--role` or `--object` you asked for does not exist there) does not stop the run: it is listed as **UNREACHABLE** / **FAILED** with the reason, the others are reported, and the exit code is **6**. The same server twice in the file, a malformed line, or an empty file is a settings problem (exit 2) and nothing is run. `--port` does not apply to lines that carry their own port.

### Views: `--role` and `--object`

Both views use the same inventory, filtered; the file names carry the view (`pg_perms_HOST_role-app_user_*`, `pg_perms_HOST_object-orders-public-orders_*`), the text and HTML reports say `View: ...` under the scope, and the CSV is the same as always (no banner line). They also work with `--servers-file` and together.

* **`--role NAME`**: only the rows of that role, at every level: its attributes and memberships, its own grants, and everything it holds through group chains (with `effective` and `needs_set_role`). The PUBLIC rows are left out because their grantee is not the role; `--with-public` adds them. An unknown role, or one hidden by `role_include` / `role_exclude`, is an error.
* **`--object SPEC`**: the reverse lookup. `SPEC` is `DB.SCHEMA.OBJECT`, `SCHEMA.OBJECT` (needs `--db` or `--all-dbs`) or `SCHEMA`; put double quotes around a part that holds a dot (`'"my.schema".orders'`); names are never patterns (`*` is a name). An object is a table, view, materialized view, sequence, function or procedure (found by name, without the argument list), type or foreign table. The report lists every role that can reach it and how: direct grants, group chains, `PUBLIC`, the owner once and the roles that reach the owner through memberships, superusers and `rds_superuser` / `full_access_roles` members (database-level rows), predefined roles, column-level grants, and row-level security policies with their expressions. For the **way in** it also holds the database `CONNECT` rows and the schema rows (`USAGE`, owner, ...). `SCHEMA` alone gives the way in and the schema rows, without the objects. With `--all-dbs` every checked database that has the object is listed. It does not say that the role can really use the object: read the access path, `effective`, and the schema `USAGE` row.
* **Errors**: an unknown role, database, schema or object, a malformed `SPEC`, or a database that cannot be checked, prints a clear message, writes nothing and exits **1**. When the settings file hides the schema (`schema_include` / `schema_exclude`) the message says so.

### Role members: `--members-of`

`--members-of ROLE` answers "who belongs to this role?": every member, directly or through other roles, one row per member with the routes joined (`direct; via dev_team`) and the chain of each route in the CSV. It is a view of its own (not combined with `--role` or `--object`), works on one server at a time, and the role may be one that `role_exclude` hides (`--members-of rds_superuser` is the quick "who has it?"). Members that `role_exclude` hides stay out of the list. Files: `pg_perms_HOST_members-of-ROLE_*` (CSV, HTML, text; the header says `View: members of role ...`; the paths are printed). The CSV is Excel-safe like the others and has no banner line.

Columns: how it got in (`direct`, `via` the roles in between, `(no INHERIT)` / `(no SET)` when the membership does not allow it; PostgreSQL 16 keeps these per grant, 14 and 15 use the member's INHERIT attribute and always allow SET ROLE), can log in, inherits without SET ROLE, admin option (a superuser can always grant any role), connected now, and the flags:

* **Connected now** is `yes` or `no` from `pg_stat_activity` at the time of the run (the report's own session does not count), and `-` for a group. It is only a plain column: PostgreSQL keeps no last-login time, so it does not say "never used". A login that cannot see other people's sessions (it needs `pg_read_all_stats`, or superuser) gets `unknown`, and the log says why.
* **Risky**: `SUPERUSER`; membership of a `full_access_roles` role such as `rds_superuser` (directly or through other roles); an attribute from `risky_attributes` (default `CREATEROLE`) that the member has, or can reach with `SET ROLE` (an attribute is not inherited, so a membership without SET does not count).
* **Stale**: `password expired DATE` and `connection limit 0` on a login; for a NOLOGIN group, `NOLOGIN group, N members, no grants found` when it has members but holds no privilege of its own: it owns nothing and is granted nothing at any level (database, tablespace, parameter, schema, object, column, default privilege, foreign data, policy) in the databases of the run. Normal group roles that hold grants get no flag, and neither do predefined and `full_access_roles` roles. With `--db` only that database is read: use `--all-dbs` before you act on the flag, and `schema_include` / `schema_exclude` also decide what is seen.

**The other way: the roles it belongs to.** The same option also answers "what is this role in?". For a login it lists every role the login belongs to, directly or through other roles (`carol → app_admin → app_write` is "via app_admin"). For a role that has members and is itself in other roles, both lists are shown. Columns: how it got in (with `(no INHERIT)` / `(no SET)`), inherits without SET ROLE, SET ROLE (works all the way on at least one route), admin option (a hop on the route carries ADMIN OPTION), and **risky, gained through it**: `SUPERUSER (by SET ROLE x)` and the `risky_attributes` such as `CREATEROLE (by SET ROLE x)` (attributes come only with SET ROLE, so a route without SET does not count), and `x (full access)` for a `full_access_roles` role reached with its privileges. Roles that `role_exclude` hides are still listed here (memberships in excluded roles are always listed).

In the CSV every row reads "member is a member of role", and the column `direction` says which list it is in: `members` (role = the role you asked for) or `belongs_to` (member = the role you asked for, role = a role it belongs to). `set_role` is the SET ROLE column. Both columns come last, so the older columns keep their place; `connected_now` and `stale_flags` are blank on `belongs_to` rows.

**In the full HTML report** the arrow &#9656; is only on each role's own server row (`role_attribute`). A click opens one panel under that row with *Roles X belongs to* and *Members of X* (whichever apply); a second click closes it. A role name anywhere else (Grantee column, the role memberships, inside a panel) is a plain link: it takes you to that role's server row, clears a filter that hides it, and opens the panel. There is no new screen, and the CSV and text reports of the full inventory are unchanged. The combined report of several servers has no panels. Examples with output: [EXAMPLES.md](EXAMPLES.md) 18, 19 and 20.

**Large reports.** The HTML page carries the rows as compact data (each distinct value once) and draws 500 rows at a time as you scroll; the filters and the search run on the data, so a 300,000-row report opens in about a second. To keep the browser's memory in check, scrolling stops adding rows by itself after 20,000 drawn rows: narrow the filters, or click *Show 500 more*.

![HTML report: members of app_read](samples/report-members-of.png)
![Full HTML report with the members of app_read open](samples/report-members-expanded.png)

### E-mail

Set `email = yes` (or give `--email`; `--no-email` turns it off for one run) and fill `alert_emails` (recipients, comma-separated), optionally `alert_from` and `mail_command`. After the reports are written the script sends one message: rows by level, how many need SET ROLE, which databases were not checked, which servers were not read, and the full paths of the reports; for a several-server run, the combined report. It uses the mail program on the box: `mail_command` (one command or path, no arguments), or the first of `sendmail`, `/usr/sbin/sendmail`, `/usr/lib/sendmail`, `mail`, `mailx`. With `sendmail` (a command whose name starts with `sendmail`) the message is a complete MIME mail with the reports attached; any other command is run as `COMMAND -s SUBJECT [-r FROM] RECIPIENTS` and gets the text only. The reports hold no password or secret value (masking), so the mail does not either. If sending fails (no mail program, or it exits with an error) the reports stay, a warning says why, and the exit code is **7**.

Password sources, in order: `--password`, `PGPASSWORD`, then `.pgpass` (`PGPASSFILE`) (see *Password*). With `auth = iam` the script asks the AWS CLI for a token with `aws rds generate-db-auth-token --hostname HOST --port PORT --username LOGIN --region REGION` for **that server's port**, and uses it as the password. The token is never printed. Use `sslmode` `require` or stronger with IAM.

## Running on Windows (Git Bash)

The same script runs in **Git Bash** on Windows and on Linux, with the same output. What you need in Git Bash: `psql.exe` and `jq.exe` on the `PATH` (jq 1.6 or newer), and the script together with its `lib` folder.

```bash
export PATH="$PATH:/c/Program Files/PostgreSQL/17/bin"      # psql.exe (add the line to ~/.bashrc to keep it)
./pg_perms_inventory.sh --check-conf --server orders-prd.cluster-xxxx.us-east-1.rds.amazonaws.com --all-dbs
./pg_perms_inventory.sh --server orders-prd.cluster-xxxx.us-east-1.rds.amazonaws.com --all-dbs -o /c/Users/me/Documents/pg-reports
```

What the script does for you, and what to know:

- **CR+LF from `jq.exe` / `psql.exe`.** Windows programs can end every output line with a carriage return. The script strips it from everything `jq` prints (and from the `psql` error text and the IAM token), so a database is never read as `mydb<CR>` (that was `internal check failed: some databases have no check result`). The reports have LF line ends; Excel opens the CSV as it is.
- **Line ends of the files.** `.gitattributes` keeps the script, `lib/`, the settings file and the SQL at LF, so a `git clone` with `core.autocrlf=true` still gives a script bash can run. Download the zip from a release if you do not use git. A settings file or servers file saved by Notepad with CR+LF is read fine.
- **Folders.** `-o`, `--conf`, `--servers-file` and the settings `output_dir` / `servers_file` accept `C:\folder`, `C:/folder` or `/c/folder`. After the output list, a line `Windows folder: C:\...` shows the folder the way Explorer writes it (the file paths above it are Git Bash paths: `/c/Users/me/...` is `C:\Users\me\...`).
- **Password.** `--password VALUE`, `PGPASSWORD`, `~/.pgpass` and `PGPASSFILE` all work. `psql.exe` does not read `~/.pgpass` by itself (it looks in `%APPDATA%\postgresql\pgpass.conf`), so the script points it at `~/.pgpass`. `psql` never stops to ask for a password inside the script (`-w`). `--password` with no value asks on the terminal; in a Git Bash window that is a real terminal, in a pipe or a scheduled task it is not (use `--password VALUE` or `PGPASSWORD`).
- **Names with accents.** The script asks `psql.exe` for UTF-8 (`PGCLIENTENCODING`), whatever the Windows code page is, so role and database names with accents come back unchanged.
- **TLS.** For `sslmode = verify-ca` / `verify-full`, `psql.exe` looks for the root certificate in `%APPDATA%\postgresql\root.crt`; or set `PGSSLROOTCERT`.
- **E-mail** (`email = yes`) needs `sendmail` or `mail`, which Git Bash does not have; set `mail_command` to a command that reads a message on standard input, or use the reports from the output folder.
- **What is not changed on Windows:** file modes (`chmod 600`) have no effect on NTFS, so the debug folder is private only through your user profile's permissions.
- If it still fails, run it with `--debug` and look at `scope.json` and `versions.txt` in the debug folder (`cat -A scope.json` shows a stray carriage return as `^M`).

Tested in CI on `windows-latest` (Git Bash, PostgreSQL 17, jq 1.8 and 1.6) and on Linux (PostgreSQL 14 to 17; jq 1.6, 1.7, 1.8): `tests/windows_smoke.sh` runs the script under Git Bash against a real server; the Linux suite also puts a CR+LF layer in front of `jq` and `psql` to prove the CR handling.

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
* **`pg_read_all_stats`**: optional. Only the *Connected now* column of the members views (`--members-of`) needs it: without it the login sees only its own sessions, and the column says `unknown`.
* No superuser, no `rds_superuser`, no write privilege of any kind.

## Read-only guarantee

* Every query runs in one `BEGIN READ ONLY` transaction (it can change nothing, so the final `COMMIT` has nothing to commit); the session also starts with `default_transaction_read_only = on`.
* `statement_timeout` (setting) is set inside the transaction, so a slow server cannot hold the audit login for long.
* The script only runs `SELECT`s against the catalogs (`pg_roles`, `pg_auth_members`, `pg_stat_activity` (client sessions per login, for "connected now"), `pg_database`, `pg_tablespace`, `pg_db_role_setting`, `pg_parameter_acl`, and per database `pg_namespace`, `pg_class`, `pg_attribute`, `pg_proc`, `pg_type`, `pg_language`, `pg_policy`, `pg_default_acl`, `pg_foreign_*`, `pg_user_mappings`). It never reads table data.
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
| `risky_attributes` | `CREATEROLE` | Role attributes that make a member risky in the members views, besides `SUPERUSER` and members of `full_access_roles`. Any of `CREATEROLE`, `CREATEDB`, `REPLICATION`, `BYPASSRLS` (any case), comma-separated; empty = only `SUPERUSER` and `full_access_roles`. |
| `schema_include` / `schema_exclude` | `*` / `pg_catalog,information_schema,pg_toast` | Schemas listed at the schema, object and default levels: matching the include list and not the exclude list. Temporary schemas are never listed. |
| `collapse_same_schema` | `yes` | One `all tables (N)` row when a role holds the same privileges on every table (view, sequence, ...) of a schema. |
| `collapse_names_max` | `25` | How many names the note of a collapsed row lists before `... and N more`. |
| `mask_patterns` | `*password*,*token*,*secret*,*key*` | A role setting, or a foreign wrapper / server / user-mapping option, whose name matches is shown as `********`. Case ignored. The user-mapping `password` option is always masked. |
| `output_dir` | `./reports` | Created when missing. |
| `output_prefix` | `pg_perms` | Start of every file name. |
| `output_formats` | `csv,html,txt` | Any of the three. |
| `servers_file` | empty | The servers of a several-server run, one `HOST[:PORT]` per line (see *Several servers*). Empty = not used. |
| `email` | `no` | `yes`: send the summary by e-mail after the reports are written (`--email` / `--no-email` for one run). |
| `alert_emails` | empty | Recipients, comma-separated. Required when e-mail is on. |
| `alert_from` | empty | Sender address. Empty = the mail program's default. |
| `mail_command` | empty | `sendmail`, `mail`, `mailx` or a path; no arguments. Empty = the first one installed. |

## The reports

**CSV** (`.csv`): one row per role, object and access path. `level` is one of `server`, `database`, `schema`, `object`, `default`, `fdw`. Columns: `server, port, database, level, object_type, schema, object, column, grantee, role_can_login, privilege, grantable, granted_by, access_path, effective, needs_set_role, notes, collected_at`. It is **Excel-safe**: a value that starts with `=`, `+`, `-`, `@`, a tab or a carriage return, or that Excel would turn into a number or a date (`0123`, `1E5`, `2026-01-02`), is written as `="value"`, so Excel shows the text and never runs a formula. A UTF-8 byte-order mark is added so Excel shows the `→` in access paths correctly. There is no region or banner line above the header.

**HTML** (`.html`, one file, no external resources): the database list at the top with a status and a click-to-filter row for each database; summary cards; filters for Role, Level, Database and free text; Auto / Light / Dark theme; the server is shown as `host:port`. Names from the server are escaped.

**TXT** (`.txt`): the same content for a terminal or a ticket.

**`--members-of` files** (see *Role members*): CSV columns `server, port, role, member, member_type, can_login, how_it_got_in, membership_chain, inherits_without_set_role, admin_option, connected_now, risky_flags, stale_flags, collected_at, direction, set_role` (`direction`: `members` or `belongs_to`, see *Role members*); the HTML and text reports have the same header as above and the two tables (*Roles X belongs to*, *Members of X*) in place of the privilege table.

## Troubleshooting

### A level is missing, or a database shows no schemas

Look at the log first. Every checked database gets one line:

```
[INFO] database orders: 5 schemas, 10 tables (with views and sequences), 3 functions, 2 types, 4 default-privilege entries, 5 foreign-data objects
```

If a checked database returns **0 schemas or 0 objects** the script says so loudly, and the reports show **checked, 0 objects** (HTML pill, TXT status column) instead of a plain "Checked":

```
[WARN] database orders: checked, but 0 schemas were returned (5 left out by schema_include = zzz_matches_nothing and schema_exclude = pg_catalog,information_schema,pg_toast). ...
```

Check, in this order:

- **Filters.** `schema_include` / `schema_exclude` hide schemas; the log says how many (`left out by schema_include / schema_exclude`). `role_include` / `role_exclude` hide rows of roles such as `rds*` and `pg_*` (`left out by role_include / role_exclude: N rows`; the HTML and TXT show the same under the cards / in the header). Set the setting empty or `*` to see everything.
- **Really empty.** A database with no user schemas legitimately gives 0. Compare with `psql -d DB -c '\dn'` as the audit login.
- **Same download.** The script and `lib/` must come from the same download. A mismatch is reported as a lib / script mismatch and exit 3.

### `--debug`: keep what the run collected

```bash
./pg_perms_inventory.sh --server HOST --all-dbs --debug
```

Everything the normal run does, plus a folder `debug_<server>_<timestamp>/` in the output folder (mode 700, files 600) and the same folder as `.tar.gz` when `tar` exists. The temporary folder of the run is kept too and its path is printed (delete it when done). The last log lines are:

```
[INFO] --debug: debug folder: /home/dba/out/debug_HOST-5432_20261203_160452 (and ….tar.gz when tar is installed)
[INFO] --debug: temporary folder kept: /tmp/pg_perms_inventory.Cdnc9G (raw results of this run, secret option values masked; delete it when you are done)
```

| File | What it holds |
|---|---|
| `README.txt` | What each file is. |
| `versions.txt` | Script, `psql`, `jq`, `bash` and system versions; server, login and the password **source** (never the value). |
| `settings.txt` | The settings in effect. |
| `scope.json`, `status.json` | The databases looked at, and per database `checked` / the reason it was not. |
| `schema_inc.json`, `schema_exc.json` | `schema_include` / `schema_exclude` as regular expressions. An empty list would match no schema, and the script stops with exit 3 instead. |
| `databases.json`, `db_N_<name>.json` | Raw facts of each checked database, as returned by the server. |
| `dbfacts.json` | The same facts merged as `{database: facts}`. Its keys must be exactly the checked databases (checked before the report is built). |
| `facts_counts.json`, `summary.json` | Sizes of the server-level facts; the report summary and per-database counts (`n_schemas`, `n_tables`, `n_objects`, `n_defaults`, `n_fdw`, `n_hidden_schemas`). |

No password or IAM token is in the folder. Values of secret-looking options of foreign servers, user mappings and role settings are masked (`********`). Names of roles, schemas and tables are real, so treat the folder as confidential.

### Exit 3: `internal check failed`

The script cross-checks its own steps and refuses to write a report that would silently lack data: the merged facts must cover exactly the checked databases, every regular-expression list must have the expected entries, and every checked database must be in the built inventory. A failure says which check, writes no report, and `--debug` keeps the evidence. The message names the databases that have no result and shows the names the run went through (`printf %q` style: a stray carriage return would show as `\r`); on Windows that was the symptom of a CR from `jq.exe`, which is now stripped (see Running on Windows).

### Authentication

If the log shows `auth: PGPASSWORD` when you expected `.pgpass`, an exported `PGPASSWORD` (or `--password`) wins over `.pgpass`; unset it. With `--password` and no terminal (cron, a pipe) the script stops with exit 1 and says so.

## Exit codes

| Code | Meaning |
|---|---|
| 0 | Done, every database was checked. |
| 1 | Usage error (options, or an unknown role / database / schema / object). |
| 2 | Problem in the settings file or the servers file. |
| 3 | Cannot connect or query, or an internal check failed (see *Troubleshooting*). |
| 4 | Cannot write the output. |
| 5 | Reports written, but some databases could not be checked (listed as **Not checked**). |
| 6 | Reports written, but at least one server of a servers file could not be read (listed as **UNREACHABLE** / **FAILED** with the reason). |
| 7 | Reports written, but the e-mail could not be sent. |

Code 1 also covers an unknown role, database, schema or object for `--role` / `--object`, and code 2 a bad servers file. When several apply, 7 wins over 6, and 6 over 5.

## Tests

```bash
tests/run_tests.sh                       # needs psql, jq, python3, openssl and PostgreSQL server binaries
PG_BINDIR=/usr/lib/postgresql/17/bin PG_BINDIR_B=/usr/lib/postgresql/14/bin tests/run_tests.sh   # two different versions
PYTHON_PLAYWRIGHT=/path/to/python CHROME=/usr/bin/google-chrome tests/run_tests.sh               # also drive the HTML in a browser
tests/windows_smoke.sh                   # one throw-away server; runs on Linux and in Git Bash (PG_BINDIR = the bin folder of the server)
shellcheck pg_perms_inventory.sh tests/run_tests.sh tests/windows_smoke.sh
```

The suite also covers the views, several servers and e-mail (a stand-in `sendmail` / `mailx` saves the message; nothing is sent).

The suite starts **two throw-away servers on two ports** (default 55432 and 55433, `PG_PORT_A` / `PG_PORT_B`), each with its own password for the same login, SSL on and SCRAM, loads `tests/fixture.sql` (simulated `rdsadmin` / `rds_superuser`, group chains, a NOINHERIT member, databases that cannot be checked, secret-looking role settings, role names that try to break CSV and HTML, and in `orders` and `billing`: schemas, tables with the same and with different privileges, a column grant, functions, a procedure, types, row-level security policies, default privileges, a postgres_fdw server with user mappings that carry passwords, and a foreign table), and runs the script against both. It checks the CSV, HTML and TXT, masking, Excel-safety, the not-checked databases, the port-specific `.pgpass` and IAM token, that no `*` pattern is ever expanded by the shell (decoy files are in the working folder), that user-mapping options are hidden from a login that may not read them and masked for a superuser that may, and, from the server log, that the audit login only reads. Nothing outside a temporary folder is touched and nothing is installed. The same suite runs in GitHub Actions on every push and pull request (`.github/workflows/ci.yml`): shellcheck, then the tests on PostgreSQL 14, 15, 16 and 17 with both servers on the same version, and on the mixed pairs 14 + 17 and 17 + 14, each with the two servers on ports 55432 and 55433. A second job (`tests-tools`) runs the same suite with the **psql 18** client and **jq 1.8.2** against PostgreSQL 14 and 17 (14 + 14, 17 + 17, 14 + 17), and with psql 14 and jq 1.6 (the jq binaries are downloaded from the jq release and verified by SHA-256). The suite also covers mixed-case, spaced, dashed and quoted role names, a checked database with no facts, the empty-regex and key-mismatch guards, a symlinked script, `--debug`, and `--password` (prompt, precedence, never logged).

## License

MIT.
