# Changelog

## Unreleased (0.1.0)

First release, built in small pull requests.

* PR 1: server level and database level. Role attributes, memberships with admin / inherit / set, predefined roles and `rds_superuser`, masked per-role settings, tablespace and parameter privileges; database `CONNECT` / `CREATE` / `TEMP` grouped, owner once, `PUBLIC`, and a database list with status Checked / Not checked. CSV (Excel-safe, with a `port` column), HTML (filters, click-to-filter database list, Auto / Light / Dark) and TXT. One settings file. `.pgpass`, `PGPASSWORD` or an IAM token for the server's own port. Test suite on two ports and PostgreSQL 14 to 17.
