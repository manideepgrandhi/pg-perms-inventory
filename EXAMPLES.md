# Examples

Real output from the test fixture (two throw-away servers on 127.0.0.1, ports 55432 and 55433). Host and role names are fake. File paths are shown as if the script lives in `/home/dba/pg-perms-inventory`.

## 1. Check the settings, no connection

```
$ ./pg_perms_inventory.sh --check-conf --server orders-prd.cluster-xxxx.us-east-1.rds.amazonaws.com:5433 --all-dbs
Settings file: /home/dba/pg-perms-inventory/pg_perms_inventory.conf
Settings in effect (name, value, source: conf = the settings file, CLI = command line):
  default_port             5432                                     conf
  login                    secaudit_ro                              conf
  maintenance_db           postgres                                 conf
  sslmode                  require                                  conf
  connect_timeout          10                                       conf
  statement_timeout        30s                                      conf
  auth                     pgpass                                   conf
  aws_profile              (empty)                                  conf
  aws_region               (empty)                                  conf
  skip_databases           rdsadmin,template0,template1             conf
  role_include             *                                        conf
  role_exclude             rds*,pg_*                                conf
  full_access_roles        rds_superuser                            conf
  owners_once              yes                                      conf
  schema_include           *                                        conf
  schema_exclude           pg_catalog,information_schema,pg_toast   conf
  collapse_same_schema     yes                                      conf
  mask_patterns            *password*,*token*,*secret*,*key*        conf
  output_dir               ./reports                                conf
  output_prefix            pg_perms                                 conf
  output_formats           csv,html,txt                             conf
  servers_file             (empty)                                  conf
  email                    no                                       conf
  alert_emails             (empty)                                  conf
  alert_from               (empty)                                  conf
  mail_command             (empty)                                  conf
Server: orders-prd.cluster-xxxx.us-east-1.rds.amazonaws.com  port 5433  (from --server HOST:PORT)
The configuration is valid.
```

## 2. Every database of the server on port 55432 (exit code 5: two databases not checked)

```
$ ./pg_perms_inventory.sh --server 127.0.0.1:55432 --all-dbs -o samples
2026-12-03 11:41:06 [INFO] server 127.0.0.1:55432 (port from --server HOST:PORT)
2026-12-03 11:41:06 [INFO] auth: .pgpass / PGPASSWORD (user secaudit_ro)
2026-12-03 11:41:06 [INFO] connected: PostgreSQL 17.12 (read-only transaction, statement_timeout=30s)
2026-12-03 11:41:06 [INFO] mode: --all-dbs
2026-12-03 11:41:06 [INFO] databases: 3 checked (billing, orders, postgres); not checked: parked (the database does not allow connections (datallowconn is off)); reporting (permission denied for database "reporting")
2026-12-03 11:41:06 [INFO] role filters: include *; exclude rds*,pg_*; full access roles: rds_superuser; owners_once=yes
2026-12-03 11:41:06 [INFO] schema filters: include *; exclude pg_catalog,information_schema,pg_toast (used from the schema level on)
2026-12-03 11:41:06 [INFO] roles: 19 (11 logins, 8 group roles); PUBLIC grants always included
2026-12-03 11:41:06 [INFO] rows: server 38, database 37; total 75 (need SET ROLE: 2); grouped by role, object and access path
2026-12-03 11:41:06 [WARN] some databases could not be checked: parked (the database does not allow connections (datallowconn is off)); reporting (permission denied for database "reporting")
Output (3 files):
  /home/dba/pg-perms-inventory/samples/pg_perms_127-0-0-1-55432_20261203_114106.csv
  /home/dba/pg-perms-inventory/samples/pg_perms_127-0-0-1-55432_20261203_114106.html
  /home/dba/pg-perms-inventory/samples/pg_perms_127-0-0-1-55432_20261203_114106.txt
$ echo $?
5
```

The top of the text report (`samples/pg_perms_127-0-0-1-55432_*.txt`):

```
PostgreSQL permissions inventory
Server:      127.0.0.1:55432
PostgreSQL:  PostgreSQL 17.12
Generated:   2026-12-03 11:41:06 IST (2026-12-03 06:11:06 UTC)
Scope:       all databases (billing, orders, parked, postgres, reporting)
Session:     read-only transaction, statement_timeout=30s
Roles:       include *; exclude rds*,pg_*  (memberships in excluded roles are still listed)
Schemas:     include *; exclude pg_catalog,information_schema,pg_toast
Totals:      75 rows; 19 roles (11 logins, 8 groups); 2 need SET ROLE; 3 of 5 databases checked

Databases
  DATABASE   OWNER          ROLES  STATUS       WHO CAN CONNECT
  billing    billing_owner  6      checked      app_ro, app_rw, billing_app, billing_owner, etl_svc, postgres, secaudit_ro (no PUBLIC)
  orders     app_owner      11     checked      PUBLIC (all roles)
  parked     postgres       11     NOT CHECKED  PUBLIC (all roles)  [the database does not allow connections (datallowconn is off)]
  postgres   postgres       11     checked      PUBLIC (all roles)
  reporting  report_owner   3      NOT CHECKED  postgres, report_owner, report_user (no PUBLIC)  [permission denied for database "reporting"]
```

Open the HTML report (`samples/*.html`) in a browser: click a database row to filter the table to it. The CSV opens in Excel without formula warnings.

## 3. Another port, another password (`.pgpass` carries one line per port)

```
$ ./pg_perms_inventory.sh --server 127.0.0.1:55433 --all-dbs --formats txt -o samples
```

The same login, a different `.pgpass` line, a file named for port 55433, and the `role_only_on_b` role that exists only on that server.

## 4. One database

```
$ ./pg_perms_inventory.sh --server 127.0.0.1:55432 --db orders
```

Server-level rows plus the rows of `orders`; exit code 0 when `orders` could be checked.
