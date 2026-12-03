# Changelog

## Unreleased (0.1.0)

First release, built in small pull requests.

* PR 1: server level and database level. Role attributes, memberships with admin / inherit / set, predefined roles and `rds_superuser`, masked per-role settings, tablespace and parameter privileges; database `CONNECT` / `CREATE` / `TEMP` grouped, owner once, `PUBLIC`, and a database list with status Checked / Not checked. CSV (Excel-safe, with a `port` column), HTML (filters, click-to-filter database list, Auto / Light / Dark) and TXT. One settings file. `.pgpass`, `PGPASSWORD` or an IAM token for the server's own port. Test suite on two ports and PostgreSQL 14 to 17.
* PR 2: schema, object, default-privilege and foreign-data levels. Schemas (owner once, USAGE / CREATE grouped, `schema_include` / `schema_exclude`); tables, views, materialized views, sequences, functions, procedures, types and domains, languages; column-level grants; row-level security policies; `collapse_same_schema` (one `all tables (N)` row, names in the notes, `collapse_names_max`); owners shown once per schema (`owners_once`); default privileges; foreign data wrappers, servers, user mappings (remote user shown, password and secret-looking options masked, `hidden (needs owner or superuser)` when the login cannot read them) and foreign tables with their server. The HTML Level filter and the summary cards cover the new levels; each database is read in one read-only transaction. New setting `collapse_names_max`. Tests extended (fixture with schemas, RLS, defaults, postgres_fdw), run on two ports and PostgreSQL 14 to 17.
