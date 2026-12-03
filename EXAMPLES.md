# Examples

Real output from the test fixture: two throw-away servers on 127.0.0.1 (ports 55432 and 55433), PostgreSQL 17, with simulated `rdsadmin` / `rds_superuser`, schemas, tables, policies, default privileges and a postgres_fdw server. Host, role and object names are fake. File paths are shown as if the script lives in `/home/dba/pg-perms-inventory`. The files these examples came from are in [samples/](samples/): [`pg_perms_127-0-0-1-55432_20261203_121159`](samples/pg_perms_127-0-0-1-55432_20261203_121159.txt) (CSV, [HTML](samples/pg_perms_127-0-0-1-55432_20261203_121159.html) and TXT) and [`pg_perms_127-0-0-1-55433_20261203_121159.txt`](samples/pg_perms_127-0-0-1-55433_20261203_121159.txt).

In the text report each line is `level  object type  object  grantee  privilege  access path`, then the notes after `--`. The excerpts below keep only the lines that show the point; no line is edited.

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
  collapse_names_max       25                                       conf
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
2026-12-03 12:11:58 [INFO] server 127.0.0.1:55432 (port from --server HOST:PORT)
2026-12-03 12:11:58 [INFO] auth: .pgpass / PGPASSWORD (user secaudit_ro)
2026-12-03 12:11:58 [INFO] connected: PostgreSQL 17.12 (read-only transaction, statement_timeout=30s)
2026-12-03 12:11:58 [INFO] mode: --all-dbs
2026-12-03 12:11:59 [INFO] databases: 3 checked (billing, orders, postgres); not checked: parked (the database does not allow connections (datallowconn is off)); reporting (permission denied for database "reporting")
2026-12-03 12:11:59 [INFO] role filters: include *; exclude rds*,pg_*; full access roles: rds_superuser; owners_once=yes
2026-12-03 12:11:59 [INFO] schema filters: include *; exclude pg_catalog,information_schema,pg_toast; collapse_same_schema=yes
2026-12-03 12:11:59 [INFO] roles: 20 (12 logins, 8 group roles); PUBLIC grants always included
2026-12-03 12:11:59 [INFO] rows: server 39, database 42, schema 43, object 72, default 4, fdw 20; total 220 (need SET ROLE: 18); grouped by role, object and access path
2026-12-03 12:11:59 [WARN] some databases could not be checked: parked (the database does not allow connections (datallowconn is off)); reporting (permission denied for database "reporting")
Output (3 files):
  /home/dba/pg-perms-inventory/samples/pg_perms_127-0-0-1-55432_20261203_121159.csv
  /home/dba/pg-perms-inventory/samples/pg_perms_127-0-0-1-55432_20261203_121159.html
  /home/dba/pg-perms-inventory/samples/pg_perms_127-0-0-1-55432_20261203_121159.txt
$ echo $?
5
```

The top of the text report:

```
PostgreSQL permissions inventory
Server:      127.0.0.1:55432
PostgreSQL:  PostgreSQL 17.12
Generated:   2026-12-03 12:11:59 IST (2026-12-03 06:41:59 UTC)
Scope:       all databases (billing, orders, parked, postgres, reporting)
Session:     read-only transaction, statement_timeout=30s
Roles:       include *; exclude rds*,pg_*  (memberships in excluded roles are still listed)
Schemas:     include *; exclude pg_catalog,information_schema,pg_toast
Totals:      220 rows; 20 roles (12 logins, 8 groups); 18 need SET ROLE; 3 of 5 databases checked

Databases
  DATABASE   OWNER          ROLES  STATUS       WHO CAN CONNECT
  billing    billing_owner  7      checked      app_ro, app_rw, billing_app, billing_owner, etl_svc, postgres, secaudit_ro, secaudit_super (no PUBLIC)
  orders     app_owner      12     checked      PUBLIC (all roles)
  parked     postgres       12     NOT CHECKED  PUBLIC (all roles)  [the database does not allow connections (datallowconn is off)]
  postgres   postgres       12     checked      PUBLIC (all roles)
  reporting  report_owner   4      NOT CHECKED  postgres, report_owner, report_user, secaudit_super (no PUBLIC)  [permission denied for database "reporting"]
```

`samples/report-light.png` and `samples/report-dark.png` show the HTML report; click a database row to filter the table to it, or use the Level filter (server, database, schema, object, default, fdw). `samples/report-light-objects.png` is the same page filtered to database `orders`, level `object`.

## 3. Schema level: owner once, USAGE / CREATE grouped, members of the owner, a NOINHERIT member

```
  schema    schema                reporting                                       app_owner (group)       OWNER                           direct                             -- schema owner; implicit USAGE and CREATE on this schema
  schema    schema                reporting                                       app_ro (group)          USAGE                           direct                           
  schema    schema                reporting                                       app_rw (group)          CREATE, USAGE                   direct                           
  schema    schema                reporting                                       app_rw (group)          ALL                             app_rw → app_owner                 -- full access as a member of app_owner, the schema owner
  schema    schema                reporting                                       app_user (login)        CREATE, USAGE                   app_user → app_rw                  -- inherited through the membership chain
  schema    schema                reporting                                       app_user (login)        ALL                             app_user → app_rw → app_owner      -- full access as a member of app_owner, the schema owner
  schema    schema                reporting                                       dba_manideep (login)    CREATE, USAGE                   dba_manideep → app_rw              -- inherited through the membership chain
  schema    schema                reporting                                       dba_manideep (login)    ALL                             dba_manideep → app_rw → app_owner  -- full access as a member of app_owner, the schema owner
  schema    schema                reporting                                       etl_svc (login)         USAGE                           etl_svc → app_ro                   [not effective]  [needs SET ROLE]  -- held through membership without INHERIT; effective only after SET ROLE app_ro
  schema    schema                reporting                                       report_user (login)     USAGE                           report_user → app_ro               [not effective]  [needs SET ROLE]  -- held through membership without INHERIT; effective only after SET ROLE app_ro
```

`app_owner` owns `reporting`, so it is listed once as OWNER and each role that reaches `app_owner` through memberships gets one `ALL` row with its chain. `app_rw` holds `CREATE, USAGE` on one row. `report_user` reaches `app_ro` through a membership without INHERIT, so its `USAGE` is **not effective** and **needs SET ROLE**.

## 4. Object level: the same privileges on every table of a schema are one row

```
  object    table                 public.all tables (3)                           app_ro (group)          SELECT                          direct                             -- same privileges on all 3 tables in public (customers, order_items, orders)
  object    table                 public.all tables (3)                           app_rw (group)          SELECT, INSERT, UPDATE, DELETE  direct                             -- same privileges on all 3 tables in public (customers, order_items, orders)
  object    table                 public.all tables (3)                           app_user (login)        SELECT, INSERT, UPDATE, DELETE  app_user → app_rw                  -- inherited through the membership chain; same privileges on all 3 tables in public (customers, order_items, orders)
  object    table                 public.all tables (3)                           dba_manideep (login)    SELECT, INSERT, UPDATE, DELETE  dba_manideep → app_rw              -- inherited through the membership chain; same privileges on all 3 tables in public (customers, order_items, orders)
  object    table                 public.all tables (3)                           etl_svc (login)         SELECT                          etl_svc → app_ro                   [not effective]  [needs SET ROLE]  -- held through membership without INHERIT; effective only after SET ROLE app_ro; same privileges on all 3 tables in public (customers, order_items, orders)
  object    table                 public.all tables (3)                           report_user (login)     SELECT                          report_user → app_ro               [not effective]  [needs SET ROLE]  -- held through membership without INHERIT; effective only after SET ROLE app_ro; same privileges on all 3 tables in public (customers, order_items, orders)
  object    table                 public.customers                                etl_svc (login)         SELECT, INSERT, UPDATE          direct                           
  object    table                 public.order_items                              etl_svc (login)         SELECT, INSERT, UPDATE          direct                           
  object    table                 public.orders                                   app_user (login)        SELECT                          direct                           
  object    table                 public.orders                                   etl_svc (login)         SELECT, INSERT, UPDATE, DELETE  direct                           
```

`app_rw` and `app_ro` hold the same privileges on all three tables of `public`, so each has one `all tables (3)` row with the table names in the notes. `etl_svc` holds a different set on `orders` than on the other two tables, so it is listed table by table. Set `collapse_same_schema = no` for a row per table. The same applies to views, sequences, functions, procedures, types and languages, one kind at a time.

The owner of the objects of a schema is shown once (`owners_once = yes`), with the roles that reach the owner through memberships:

```
  object    owned_objects         public.all objects owned by app_owner (11)      app_owner (group)       OWNER                           direct                             -- owns 2 functions, 1 procedure, 3 sequences, 3 tables, 2 types in public; implicit full access to them, not repeated on each object
  object    owned_objects         public.all objects owned by app_owner (11)      app_rw (group)          ALL                             app_rw → app_owner                 -- full access as a member of app_owner, the owner of these objects
  object    owned_objects         public.all objects owned by app_owner (11)      app_user (login)        ALL                             app_user → app_rw → app_owner      -- full access as a member of app_owner, the owner of these objects
  object    owned_objects         public.all objects owned by app_owner (11)      dba_manideep (login)    ALL                             dba_manideep → app_rw → app_owner  -- full access as a member of app_owner, the owner of these objects
```

## 5. Column-level grants and row-level security policies

```
  object    column                public.customers (name)                         etl_svc (login)         UPDATE                          direct                           
  object    column                public.customers (ssn)                          dba_manideep (login)    SELECT                          direct                           
  object    rls_policy            public.customers                                app_rw (group)          ALL                             direct                             -- policy customers_by_tenant (permissive); USING ((tenant_id = (current_setting('app.tenant_id'::text, true))::integer)); RLS enabled on public.customers; not forced: the table owner bypasses it
  object    rls_policy            public.customers                                app_user (login)        ALL                             app_user → app_rw                  -- policy customers_by_tenant (permissive); USING ((tenant_id = (current_setting('app.tenant_id'::text, true))::integer)); RLS enabled on public.customers; not forced: the table owner bypasses it; inherited through the membership chain
  object    rls_policy            public.customers                                dba_manideep (login)    ALL                             dba_manideep → app_rw              -- policy customers_by_tenant (permissive); USING ((tenant_id = (current_setting('app.tenant_id'::text, true))::integer)); RLS enabled on public.customers; not forced: the table owner bypasses it; inherited through the membership chain
  object    rls_policy            public.orders                                   app_rw (group)          UPDATE                          direct                             -- policy orders_no_zero (restrictive); USING ((id > 0)); RLS enabled on public.orders; forced: the table owner is subject to it too
  object    rls_policy            public.orders                                   app_user (login)        UPDATE                          app_user → app_rw                  -- policy orders_no_zero (restrictive); USING ((id > 0)); RLS enabled on public.orders; forced: the table owner is subject to it too; inherited through the membership chain
  object    rls_policy            public.orders                                   dba_manideep (login)    UPDATE                          dba_manideep → app_rw              -- policy orders_no_zero (restrictive); USING ((id > 0)); RLS enabled on public.orders; forced: the table owner is subject to it too; inherited through the membership chain
  object    rls_policy            public.orders                                   PUBLIC                  SELECT                          PUBLIC                             -- policy orders_read_all (permissive); USING (true); RLS enabled on public.orders; forced: the table owner is subject to it too
```

A column grant fills the column (in brackets in the text report, the `column` field in the CSV). A policy has one row per role it applies to, with its command, its expressions, and whether RLS is enabled and forced on the table.

## 6. Default privileges

```
  default   function              (default)                                       PUBLIC                  NONE                            PUBLIC                             -- the built-in default PUBLIC privileges are revoked for future functions in every schema (global default) created by app_owner
  default   table                 public.(default)                                app_rw (group)          SELECT, INSERT, UPDATE, DELETE  direct                             -- future tables in public created by app_owner
  default   sequence              public.(default)                                app_rw (group)          USAGE, SELECT, UPDATE           direct                             -- future sequences in public created by app_owner
  default   table                 reporting.(default)                             app_ro (group)          SELECT                          direct                             -- future tables in reporting created by app_owner
```

One row per creating role, schema (or global), object type and grantee. A global default that revokes the built-in PUBLIC privileges is shown as `PUBLIC  NONE`.

## 7. Foreign data: servers, user mappings (passwords masked), foreign tables

```
  fdw       foreign_server        billing_prd                                     app_owner (group)       OWNER                           direct                             -- wrapper=postgres_fdw; server owner; implicit USAGE; options: host=billing.internal, port=5432, dbname=billing
  fdw       foreign_server        billing_prd                                     app_rw (group)          USAGE                           direct                             [grantable]  -- wrapper=postgres_fdw
  fdw       foreign_server        billing_prd                                     app_rw (group)          ALL                             app_rw → app_owner                 -- full access as a member of app_owner, the foreign server owner
  fdw       foreign_server        billing_prd                                     app_user (login)        USAGE                           app_user → app_rw                  [grantable]  -- wrapper=postgres_fdw; inherited through the membership chain
  fdw       foreign_server        billing_prd                                     app_user (login)        ALL                             app_user → app_rw → app_owner      -- full access as a member of app_owner, the foreign server owner
  fdw       foreign_server        billing_prd                                     dba_manideep (login)    USAGE                           dba_manideep → app_rw              [grantable]  -- wrapper=postgres_fdw; inherited through the membership chain
  fdw       foreign_server        billing_prd                                     dba_manideep (login)    ALL                             dba_manideep → app_rw → app_owner  -- full access as a member of app_owner, the foreign server owner
  fdw       foreign_server        billing_prd                                     secaudit_ro (login)     USAGE                           direct                             -- wrapper=postgres_fdw
  fdw       foreign_server        legacy_srv                                      postgres (login)        OWNER                           direct                             -- wrapper=legacy_fdw; type=rest; version=2; server owner; implicit USAGE; options: host=legacy.internal, sslkey=********; secret-looking values masked
  fdw       user_mapping          billing_prd                                     etl_svc (login)         USER MAPPING                    direct                             -- remote_user=hidden (needs owner or superuser); options hidden (needs owner or superuser)
  fdw       user_mapping          billing_prd                                     secaudit_ro (login)     USER MAPPING                    direct                             -- remote_user=self_remote; options: password=********; password and secret-looking values masked as ********
  fdw       user_mapping          legacy_srv                                      PUBLIC                  USER MAPPING                    PUBLIC                             -- remote_user=hidden (needs owner or superuser); options hidden (needs owner or superuser)
  fdw       foreign_table         warehouse.billing_customers                     app_owner (group)       OWNER                           direct                             -- foreign table on server billing_prd; remote schema billing, table customers
  fdw       foreign_table         warehouse.billing_customers                     etl_svc (login)         SELECT                          direct                             -- foreign table on server billing_prd; remote schema billing, table customers
```

The audit login can read the options of a user mapping only when it is the mapped role, the server owner (for PUBLIC mappings) or a superuser. Otherwise the row says `hidden (needs owner or superuser)`. Where the options can be read, the remote user is shown, and the password and every option whose name matches `mask_patterns` are `********`.

## 8. Choose the schemas (settings file: `schema_include = report*,public`)

```
$ ./pg_perms_inventory.sh --conf my.conf --server 127.0.0.1:55432 --db orders --formats txt -o /tmp/perms
Output (1 file):
  /tmp/perms/pg_perms_127-0-0-1-55432_20261203_121233.txt
```

The schema rows of that report:

```
  schema    schema                public                                        app_owner (group)       OWNER                           direct                             -- schema owner; implicit USAGE and CREATE on this schema; owned by pg_database_owner, which is the database owner
  schema    schema                public                                        PUBLIC                  USAGE                           PUBLIC                           
  schema    schema                reporting                                     app_owner (group)       OWNER                           direct                             -- schema owner; implicit USAGE and CREATE on this schema
  schema    schema                reporting                                     app_ro (group)          USAGE                           direct                           
  schema    schema                reporting                                     app_rw (group)          CREATE, USAGE                   direct                           
  schema    schema                reporting                                     app_user (login)        CREATE, USAGE                   app_user → app_rw                  -- inherited through the membership chain
  schema    schema                reporting                                     dba_manideep (login)    CREATE, USAGE                   dba_manideep → app_rw              -- inherited through the membership chain
  schema    schema                reporting                                     etl_svc (login)         USAGE                           etl_svc → app_ro                   [not effective]  [needs SET ROLE]  -- held through membership without INHERIT; effective only after SET ROLE app_ro
  schema    schema                reporting                                     report_user (login)     USAGE                           report_user → app_ro               [not effective]  [needs SET ROLE]  -- held through membership without INHERIT; effective only after SET ROLE app_ro
```

## 9. Another port, another password

```
$ ./pg_perms_inventory.sh --server 127.0.0.1:55433 --all-dbs --formats txt -o samples
```

The same login, a different `.pgpass` line, and a file named for port 55433: [`samples/pg_perms_127-0-0-1-55433_20261203_121159.txt`](samples/pg_perms_127-0-0-1-55433_20261203_121159.txt). The header names that port, and the `role_only_on_b` role exists only on that server:

```
PostgreSQL permissions inventory
Server:      127.0.0.1:55433
PostgreSQL:  PostgreSQL 17.12
Generated:   2026-12-03 12:11:59 IST (2026-12-03 06:41:59 UTC)

  server  role_attribute   role_only_on_b              role_only_on_b (group)              ATTRIBUTES    direct                 -- LOGIN=no; SUPERUSER=no; CREATEROLE=no; CREATEDB=no; REPLICATION=no; BYPASSRLS=no; INHERIT=yes; CONNECTION LIMIT=-1; VALID UNTIL=null
```

## 10. One database, CSV only

```
$ ./pg_perms_inventory.sh --server 127.0.0.1:55432 --db orders --formats csv -o /tmp/perms
Output (1 file):
  /tmp/perms/pg_perms_127-0-0-1-55432_20261203_121233.csv
$ echo $?
0
```
