# Changelog

Plain-English features for each published release. The What's new page is built from this file.

## Unreleased

## 1.0.0

Released 3 Dec 2026 (IST).

- `pg_perms_inventory.sh`: a read-only permissions inventory for PostgreSQL and Aurora PostgreSQL. It lists what each role can do, whether or not the role can log in, and writes an Excel-safe CSV, a self-contained HTML report and a text report, with the full path of every file printed.
- Server and database levels: role attributes, memberships with admin / inherit / set (PostgreSQL 16 keeps them per grant; 14 and 15 use the member's INHERIT flag), predefined roles and `rds_superuser`, masked per-role settings, tablespace and parameter privileges; database `CONNECT` / `CREATE` / `TEMP` grouped, owner once, `PUBLIC`, and a database list with status Checked / Not checked.
- Schema, object, default-privilege and foreign-data levels: schemas (owner once, USAGE / CREATE grouped, `schema_include` / `schema_exclude`); tables, views, materialized views, sequences, functions, procedures, types and domains, languages; column-level grants; row-level security policies; `collapse_same_schema` (one `all tables (N)` row, names in the notes, `collapse_names_max`); owners shown once per schema (`owners_once`); default privileges; foreign data wrappers, servers, user mappings (remote user shown, password and secret-looking options masked, `hidden (needs owner or superuser)` when the login cannot read them) and foreign tables with their server.
- Effective access on every level, including default privileges: group chains such as `app_user → app_rw → app_owner`, with `effective` and `needs_set_role` correct for INHERIT / NOINHERIT (PostgreSQL 16+ per membership, before 16 the member's INHERIT attribute). Members of `pg_read_all_data` / `pg_write_all_data` are listed per database with their chain.
- `--role NAME` (`--with-public`) keeps one role's own and inherited rows at every level. `--object DB.SCHEMA.OBJECT`, `SCHEMA.OBJECT` or `SCHEMA` lists every role that can reach it and how (direct, chain, PUBLIC, owner, superuser / `rds_superuser`, predefined role, column and row-security notes). An unknown role, database, schema or object is a clear message and exit 1.
- Several servers in one run (`servers_file` / `--servers-file`: one `HOST[:PORT]` per line, comments allowed): one report per server plus a combined report. A server that cannot be read is marked and the exit code is 6.
- E-mail: `--email` / `--no-email`, `alert_emails`, `alert_from`, `mail_command`. The summary is sent with sendmail (reports attached), mail or mailx. Exit 7 if sending fails (7 wins over 6, 6 over 5). The reports and the mail hold no password or secret value.
- Login with `~/.pgpass` or `PGPASSWORD`, or with an IAM token (`aws rds generate-db-auth-token`) for that server's port. The password is never taken from the command line and never printed. All settings are in one file, `pg_perms_inventory.conf`. `--check-conf` validates it without connecting. Queries run in a READ ONLY transaction.
- Exit codes: `0` ok, `1` usage (also an unknown role, database, schema or object), `2` settings or servers file, `3` connect or query, `4` output, `5` reports written but a database was not checked, `6` a server was not read, `7` the e-mail could not be sent.
- GitHub Actions: `shellcheck` plus the test suite on PostgreSQL 14, 15, 16 and 17 (both servers on the same version, and the mixed pairs 14+17 and 17+14), two ports each, for every pull request and every push to `main`.
- Built in pull requests #1 (server and database levels), #2 (schema, object, default-privilege and foreign-data levels) and #3 (effective access, `--role` / `--object`, several servers, e-mail, CI). Sample reports in [samples/](samples/) are the `*_20261203_125758*` set, the `--role` and `--object` views, the combined several-server report, and the screenshots.
