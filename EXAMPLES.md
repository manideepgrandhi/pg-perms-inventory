# Examples

Real output from the test fixture: two throw-away servers on 127.0.0.1 (ports 55432 and 55433), PostgreSQL 17, with simulated `rdsadmin` / `rds_superuser`, schemas, tables, policies, default privileges, a postgres_fdw server, a NOINHERIT chain and predefined data roles. Host, role and object names are fake. File paths are shown as if the script lives in `/home/dba/pg-perms-inventory`. The files these examples came from are in [samples/](samples/): the `*_20261203_125758*` full inventory, the `--role` and `--object` views, the combined several-server report, and (examples 18 and 19) the `--members-of` view.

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
2026-12-03 12:57:57 [INFO] server 127.0.0.1:55432 (port from --server HOST:PORT)
2026-12-03 12:57:57 [INFO] auth: .pgpass / PGPASSWORD (user secaudit_ro)
2026-12-03 12:57:57 [INFO] connected: PostgreSQL 17.12 (read-only transaction, statement_timeout=30s)
2026-12-03 12:57:57 [INFO] mode: --all-dbs
2026-12-03 12:57:58 [INFO] databases: 3 checked (billing, orders, postgres); not checked: parked (the database does not allow connections (datallowconn is off)); reporting (permission denied for database "reporting")
2026-12-03 12:57:58 [INFO] role filters: include *; exclude rds*,pg_*; full access roles: rds_superuser; owners_once=yes
2026-12-03 12:57:58 [INFO] schema filters: include *; exclude pg_catalog,information_schema,pg_toast; collapse_same_schema=yes
2026-12-03 12:57:58 [INFO] roles: 23 (13 logins, 10 group roles); PUBLIC grants always included
2026-12-03 12:57:58 [INFO] rows: server 46, database 54, schema 43, object 75, default 10, fdw 20; total 248 (need SET ROLE: 28); grouped by role, object and access path
2026-12-03 12:57:58 [WARN] some databases could not be checked: parked (the database does not allow connections (datallowconn is off)); reporting (permission denied for database "reporting")
Output (3 files):
  /home/dba/pg-perms-inventory/samples/pg_perms_127-0-0-1-55432_20261203_125758.csv
  /home/dba/pg-perms-inventory/samples/pg_perms_127-0-0-1-55432_20261203_125758.html
  /home/dba/pg-perms-inventory/samples/pg_perms_127-0-0-1-55432_20261203_125758.txt
$ echo $?
5
```

The top of the text report ([`pg_perms_127-0-0-1-55432_20261203_125758.txt`](samples/pg_perms_127-0-0-1-55432_20261203_125758.txt)):

```
PostgreSQL permissions inventory
Server:      127.0.0.1:55432
PostgreSQL:  PostgreSQL 17.12
Generated:   2026-12-03 12:57:58 IST (2026-12-03 07:27:58 UTC)
Scope:       all databases (billing, orders, parked, postgres, reporting)
Session:     read-only transaction, statement_timeout=30s
Roles:       include *; exclude rds*,pg_*  (memberships in excluded roles are still listed)
Schemas:     include *; exclude pg_catalog,information_schema,pg_toast
Totals:      248 rows; 23 roles (13 logins, 10 groups); 28 need SET ROLE; 3 of 5 databases checked

Databases
  DATABASE   OWNER          ROLES  STATUS       WHO CAN CONNECT
  billing    billing_owner  7      checked      app_ro, app_rw, billing_app, billing_owner, etl_svc, postgres, secaudit_ro, secaudit_super (no PUBLIC)
  orders     app_owner      13     checked      PUBLIC (all roles)
  parked     postgres       13     NOT CHECKED  PUBLIC (all roles)  [the database does not allow connections (datallowconn is off)]
  postgres   postgres       13     checked      PUBLIC (all roles)
  reporting  report_owner   4      NOT CHECKED  postgres, report_owner, report_user, secaudit_super (no PUBLIC)  [permission denied for database "reporting"]
```

`samples/report-light.png` and `samples/report-dark.png` show the HTML report; click a database row to filter the table to it, or use the Level filter (server, database, schema, object, default, fdw). `samples/report-light-objects.png` is the same page filtered to database `orders`, level `object`.

## 3. Schema level: owner once, USAGE / CREATE grouped, members of the owner, a NOINHERIT member

```
  schema    schema                reporting                                       app_owner (group)       OWNER                           direct                                   -- schema owner; implicit USAGE and CREATE on this schema
  schema    schema                reporting                                       app_ro (group)          USAGE                           direct
  schema    schema                reporting                                       app_rw (group)          CREATE, USAGE                   direct
  schema    schema                reporting                                       app_rw (group)          ALL                             app_rw → app_owner                       -- full access as a member of app_owner, the schema owner
  schema    schema                reporting                                       app_user (login)        CREATE, USAGE                   app_user → app_rw                        -- inherited through the membership chain
  schema    schema                reporting                                       app_user (login)        ALL                             app_user → app_rw → app_owner            -- full access as a member of app_owner, the schema owner
  schema    schema                reporting                                       dba_manideep (login)    CREATE, USAGE                   dba_manideep → app_rw                    -- inherited through the membership chain
  schema    schema                reporting                                       dba_manideep (login)    ALL                             dba_manideep → app_rw → app_owner        -- full access as a member of app_owner, the schema owner
  schema    schema                reporting                                       etl_svc (login)         USAGE                           etl_svc → app_ro                         [not effective]  [needs SET ROLE]  -- held through membership without INHERIT; effective only after SET ROLE app_ro
  schema    schema                reporting                                       report_user (login)     USAGE                           report_user → app_ro                     [not effective]  [needs SET ROLE]  -- held through membership without INHERIT; effective only after SET ROLE app_ro
```

`app_owner` owns `reporting`, so it is listed once as OWNER and each role that reaches `app_owner` through memberships gets one `ALL` row with its chain. `app_rw` holds `CREATE, USAGE` on one row. `report_user` reaches `app_ro` through a membership without INHERIT, so its `USAGE` is **not effective** and **needs SET ROLE**.

## 4. Object level: the same privileges on every table of a schema are one row

```
  object    table                 public.all tables (3)                           app_ro (group)          SELECT                          direct                                   -- same privileges on all 3 tables in public (customers, order_items, orders)
  object    table                 public.all tables (3)                           app_rw (group)          SELECT, INSERT, UPDATE, DELETE  direct                                   -- same privileges on all 3 tables in public (customers, order_items, orders)
  object    table                 public.all tables (3)                           app_user (login)        SELECT, INSERT, UPDATE, DELETE  app_user → app_rw                        -- inherited through the membership chain; same privileges on all 3 tables in public (customers, order_items, orders)
  object    table                 public.all tables (3)                           dba_manideep (login)    SELECT, INSERT, UPDATE, DELETE  dba_manideep → app_rw                    -- inherited through the membership chain; same privileges on all 3 tables in public (customers, order_items, orders)
  object    table                 public.all tables (3)                           etl_svc (login)         SELECT                          etl_svc → app_ro                         [not effective]  [needs SET ROLE]  -- held through membership without INHERIT; effective only after SET ROLE app_ro; same privileges on all 3 tables in public (customers, order_items, orders)
  object    table                 public.all tables (3)                           report_user (login)     SELECT                          report_user → app_ro                     [not effective]  [needs SET ROLE]  -- held through membership without INHERIT; effective only after SET ROLE app_ro; same privileges on all 3 tables in public (customers, order_items, orders)
  object    table                 public.customers                                etl_svc (login)         SELECT, INSERT, UPDATE          direct
  object    table                 public.order_items                              etl_svc (login)         SELECT, INSERT, UPDATE          direct
  object    table                 public.orders                                   app_user (login)        SELECT                          direct
  object    table                 public.orders                                   chain_a (login)         SELECT                          chain_a → chain_b → chain_c              [not effective]  [needs SET ROLE]  -- held through membership without INHERIT; effective only after SET ROLE chain_c
  object    table                 public.orders                                   chain_b (group)         SELECT                          chain_b → chain_c                        [not effective]  [needs SET ROLE]  -- held through membership without INHERIT; effective only after SET ROLE chain_c
  object    table                 public.orders                                   chain_c (group)         SELECT                          direct
  object    table                 public.orders                                   etl_svc (login)         SELECT, INSERT, UPDATE, DELETE  direct
```

`app_rw` and `app_ro` hold the same privileges on all three tables of `public`, so each has one `all tables (3)` row with the table names in the notes. `etl_svc` holds a different set on `orders` than on the other two tables, so it is listed table by table. Set `collapse_same_schema = no` for a row per table. The same applies to views, sequences, functions, procedures, types and languages, one kind at a time.

The owner of the objects of a schema is shown once (`owners_once = yes`), with the roles that reach the owner through memberships:

```
  object    owned_objects         public.all objects owned by app_owner (11)      app_owner (group)       OWNER                           direct                                   -- owns 2 functions, 1 procedure, 3 sequences, 3 tables, 2 types in public; implicit full access to them, not repeated on each object
  object    owned_objects         public.all objects owned by app_owner (11)      app_rw (group)          ALL                             app_rw → app_owner                       -- full access as a member of app_owner, the owner of these objects
  object    owned_objects         public.all objects owned by app_owner (11)      app_user (login)        ALL                             app_user → app_rw → app_owner            -- full access as a member of app_owner, the owner of these objects
  object    owned_objects         public.all objects owned by app_owner (11)      dba_manideep (login)    ALL                             dba_manideep → app_rw → app_owner        -- full access as a member of app_owner, the owner of these objects
```

## 5. Column-level grants and row-level security policies

```
  object    column                public.customers (name)                         etl_svc (login)         UPDATE                          direct
  object    column                public.customers (ssn)                          dba_manideep (login)    SELECT                          direct
  object    rls_policy            public.customers                                app_rw (group)          ALL                             direct                                   -- policy customers_by_tenant (permissive); USING ((tenant_id = (current_setting('app.tenant_id'::text, true))::integer)); RLS enabled on public.customers; not forced: the table owner bypasses it
  object    rls_policy            public.customers                                app_user (login)        ALL                             app_user → app_rw                        -- policy customers_by_tenant (permissive); USING ((tenant_id = (current_setting('app.tenant_id'::text, true))::integer)); RLS enabled on public.customers; not forced: the table owner bypasses it; inherited through the membership chain
  object    rls_policy            public.customers                                dba_manideep (login)    ALL                             dba_manideep → app_rw                    -- policy customers_by_tenant (permissive); USING ((tenant_id = (current_setting('app.tenant_id'::text, true))::integer)); RLS enabled on public.customers; not forced: the table owner bypasses it; inherited through the membership chain
  object    rls_policy            public.orders                                   app_rw (group)          UPDATE                          direct                                   -- policy orders_no_zero (restrictive); USING ((id > 0)); RLS enabled on public.orders; forced: the table owner is subject to it too
  object    rls_policy            public.orders                                   app_user (login)        UPDATE                          app_user → app_rw                        -- policy orders_no_zero (restrictive); USING ((id > 0)); RLS enabled on public.orders; forced: the table owner is subject to it too; inherited through the membership chain
  object    rls_policy            public.orders                                   dba_manideep (login)    UPDATE                          dba_manideep → app_rw                    -- policy orders_no_zero (restrictive); USING ((id > 0)); RLS enabled on public.orders; forced: the table owner is subject to it too; inherited through the membership chain
  object    rls_policy            public.orders                                   PUBLIC                  SELECT                          PUBLIC                                   -- policy orders_read_all (permissive); USING (true); RLS enabled on public.orders; forced: the table owner is subject to it too
```

A column grant fills the column (in brackets in the text report, the `column` field in the CSV). A policy has one row per role it applies to, with its command, its expressions, and whether RLS is enabled and forced on the table.

## 6. Default privileges, with the roles that reach the grantee

```
  default   function              (default)                                       PUBLIC                  NONE                            PUBLIC                                   -- the built-in default PUBLIC privileges are revoked for future functions in every schema (global default) created by app_owner
  default   table                 public.(default)                                app_rw (group)          SELECT, INSERT, UPDATE, DELETE  direct                                   -- future tables in public created by app_owner
  default   table                 public.(default)                                app_user (login)        SELECT, INSERT, UPDATE, DELETE  app_user → app_rw                        -- future tables in public created by app_owner; inherited through the membership chain
  default   table                 public.(default)                                dba_manideep (login)    SELECT, INSERT, UPDATE, DELETE  dba_manideep → app_rw                    -- future tables in public created by app_owner; inherited through the membership chain
  default   sequence              public.(default)                                app_rw (group)          USAGE, SELECT, UPDATE           direct                                   -- future sequences in public created by app_owner
  default   sequence              public.(default)                                app_user (login)        USAGE, SELECT, UPDATE           app_user → app_rw                        -- future sequences in public created by app_owner; inherited through the membership chain
  default   sequence              public.(default)                                dba_manideep (login)    USAGE, SELECT, UPDATE           dba_manideep → app_rw                    -- future sequences in public created by app_owner; inherited through the membership chain
  default   table                 reporting.(default)                             app_ro (group)          SELECT                          direct                                   -- future tables in reporting created by app_owner
  default   table                 reporting.(default)                             etl_svc (login)         SELECT                          etl_svc → app_ro                         [not effective]  [needs SET ROLE]  -- future tables in reporting created by app_owner; held through membership without INHERIT; effective only after SET ROLE app_ro
  default   table                 reporting.(default)                             report_user (login)     SELECT                          report_user → app_ro                     [not effective]  [needs SET ROLE]  -- future tables in reporting created by app_owner; held through membership without INHERIT; effective only after SET ROLE app_ro
```

One row per creating role, schema (or global), object type and grantee, and one row for every role that reaches a grantee through memberships (`app_user → app_rw`): that is who will hold the privilege on the objects created later. A NOINHERIT member (`report_user → app_ro`) is **not effective**. A global default that revokes the built-in PUBLIC privileges is shown as `PUBLIC  NONE`.

## 7. Foreign data: servers, user mappings (passwords masked), foreign tables

```
  fdw       foreign_server        billing_prd                                     app_owner (group)       OWNER                           direct                                   -- wrapper=postgres_fdw; server owner; implicit USAGE; options: host=billing.internal, port=5432, dbname=billing
  fdw       foreign_server        billing_prd                                     app_rw (group)          USAGE                           direct                                   [grantable]  -- wrapper=postgres_fdw
  fdw       foreign_server        billing_prd                                     app_rw (group)          ALL                             app_rw → app_owner                       -- full access as a member of app_owner, the foreign server owner
  fdw       foreign_server        billing_prd                                     app_user (login)        USAGE                           app_user → app_rw                        [grantable]  -- wrapper=postgres_fdw; inherited through the membership chain
  fdw       foreign_server        billing_prd                                     app_user (login)        ALL                             app_user → app_rw → app_owner            -- full access as a member of app_owner, the foreign server owner
  fdw       foreign_server        billing_prd                                     dba_manideep (login)    USAGE                           dba_manideep → app_rw                    [grantable]  -- wrapper=postgres_fdw; inherited through the membership chain
  fdw       foreign_server        billing_prd                                     dba_manideep (login)    ALL                             dba_manideep → app_rw → app_owner        -- full access as a member of app_owner, the foreign server owner
  fdw       foreign_server        billing_prd                                     secaudit_ro (login)     USAGE                           direct                                   -- wrapper=postgres_fdw
  fdw       foreign_server        legacy_srv                                      postgres (login)        OWNER                           direct                                   -- wrapper=legacy_fdw; type=rest; version=2; server owner; implicit USAGE; options: host=legacy.internal, sslkey=********; secret-looking values masked
  fdw       user_mapping          billing_prd                                     etl_svc (login)         USER MAPPING                    direct                                   -- remote_user=hidden (needs owner or superuser); options hidden (needs owner or superuser)
  fdw       user_mapping          billing_prd                                     secaudit_ro (login)     USER MAPPING                    direct                                   -- remote_user=self_remote; options: password=********; password and secret-looking values masked as ********
  fdw       user_mapping          legacy_srv                                      PUBLIC                  USER MAPPING                    PUBLIC                                   -- remote_user=hidden (needs owner or superuser); options hidden (needs owner or superuser)
  fdw       foreign_table         warehouse.billing_customers                     app_owner (group)       OWNER                           direct                                   -- foreign table on server billing_prd; remote schema billing, table customers
  fdw       foreign_table         warehouse.billing_customers                     etl_svc (login)         SELECT                          direct                                   -- foreign table on server billing_prd; remote schema billing, table customers
```

The audit login can read the options of a user mapping only when it is the mapped role, the server owner (for PUBLIC mappings) or a superuser. Otherwise the row says `hidden (needs owner or superuser)`. Where the options can be read, the remote user is shown, and the password and every option whose name matches `mask_patterns` are `********`.

## 8. Choose the schemas (settings file: `schema_include = report*,public`)

```
$ ./pg_perms_inventory.sh --conf my.conf --server 127.0.0.1:55432 --db orders --formats txt -o /tmp/perms
Output (1 file):
  /tmp/perms/pg_perms_127-0-0-1-55432_20261203_125844.txt
```

The schema rows of that report:

```
  schema    schema                public                                        app_owner (group)       OWNER                           direct                                   -- schema owner; implicit USAGE and CREATE on this schema; owned by pg_database_owner, which is the database owner
  schema    schema                public                                        PUBLIC                  USAGE                           PUBLIC
  schema    schema                reporting                                     app_owner (group)       OWNER                           direct                                   -- schema owner; implicit USAGE and CREATE on this schema
  schema    schema                reporting                                     app_ro (group)          USAGE                           direct
  schema    schema                reporting                                     app_rw (group)          CREATE, USAGE                   direct
  schema    schema                reporting                                     app_user (login)        CREATE, USAGE                   app_user → app_rw                        -- inherited through the membership chain
  schema    schema                reporting                                     dba_manideep (login)    CREATE, USAGE                   dba_manideep → app_rw                    -- inherited through the membership chain
  schema    schema                reporting                                     etl_svc (login)         USAGE                           etl_svc → app_ro                         [not effective]  [needs SET ROLE]  -- held through membership without INHERIT; effective only after SET ROLE app_ro
  schema    schema                reporting                                     report_user (login)     USAGE                           report_user → app_ro                     [not effective]  [needs SET ROLE]  -- held through membership without INHERIT; effective only after SET ROLE app_ro
```

## 9. Another port, another password

```
$ ./pg_perms_inventory.sh --server 127.0.0.1:55433 --all-dbs --formats txt -o samples
```

The same login, a different `.pgpass` line, and a file named for port 55433: [`pg_perms_127-0-0-1-55433_20261203_125759.txt`](samples/pg_perms_127-0-0-1-55433_20261203_125759.txt). The header names that port, and the `role_only_on_b` role exists only on that server:

```
PostgreSQL permissions inventory
Server:      127.0.0.1:55433
PostgreSQL:  PostgreSQL 17.12
Generated:   2026-12-03 12:57:59 IST (2026-12-03 07:27:59 UTC)

  server  role_attribute   role_only_on_b              role_only_on_b (group)              ATTRIBUTES    direct                 -- LOGIN=no; SUPERUSER=no; CREATEROLE=no; CREATEDB=no; REPLICATION=no; BYPASSRLS=no; INHERIT=yes; CONNECTION LIMIT=-1; VALID UNTIL=null
```

## 10. One database, CSV only

```
$ ./pg_perms_inventory.sh --server 127.0.0.1:55432 --db orders --formats csv -o /tmp/perms
Output (1 file):
  /tmp/perms/pg_perms_127-0-0-1-55432_20261203_125845.csv
$ echo $?
0
```

## 11. Effective access: chains, NOINHERIT, predefined roles

A privilege held through a group is shown once for **every path** that leads to it, as `member → group → group`. `Effective` says whether the member holds it without doing anything: every hop of the chain must inherit (PostgreSQL 16 and later keep this per membership, `GRANT g TO m WITH INHERIT FALSE`; before 16 it is the member's own INHERIT attribute). `Needs SET ROLE` says it can be used after `SET ROLE group`: every hop must allow SET (always true before PostgreSQL 16).

`chain_a` (login) is a member of `chain_b`, which is NOINHERIT and a member of `chain_c`, which holds `SELECT` on `orders`. `chain_a` inherits from `chain_b`, but `chain_b` does not inherit from `chain_c`, so `chain_a` reaches the privilege only after `SET ROLE chain_c`:

```
  object    table                 public.orders                                   chain_a (login)         SELECT                          chain_a → chain_b → chain_c              [not effective]  [needs SET ROLE]  -- held through membership without INHERIT; effective only after SET ROLE chain_c
  object    table                 public.orders                                   chain_b (group)         SELECT                          chain_b → chain_c                        [not effective]  [needs SET ROLE]  -- held through membership without INHERIT; effective only after SET ROLE chain_c
  object    table                 public.orders                                   chain_c (group)         SELECT                          direct
```

`pg_read_all_data` and `pg_write_all_data` give their members `SELECT` (or `INSERT, UPDATE, DELETE`) on every table, view and sequence and `USAGE` on every schema of every checked database. They are listed once per database and member, with the chain. `app_ro` is a member of `pg_read_all_data`; `etl_svc` is a direct member of `pg_write_all_data`; `report_user` is NOINHERIT:

```
  database  predefined_role       pg_read_all_data                                app_ro (group)          USAGE, SELECT                   app_ro → pg_read_all_data                -- pg_read_all_data: SELECT on all tables, views and sequences and USAGE on all schemas, whatever the object privileges say (row-level security still applies)
  database  predefined_role       pg_read_all_data                                etl_svc (login)         USAGE, SELECT                   etl_svc → app_ro → pg_read_all_data      [not effective]  [needs SET ROLE]  -- pg_read_all_data: SELECT on all tables, views and sequences and USAGE on all schemas, whatever the object privileges say (row-level security still applies); held through membership without INHERIT; effective only after SET ROLE pg_read_all_data
  database  predefined_role       pg_read_all_data                                report_user (login)     USAGE, SELECT                   report_user → app_ro → pg_read_all_data  [not effective]  [needs SET ROLE]  -- pg_read_all_data: SELECT on all tables, views and sequences and USAGE on all schemas, whatever the object privileges say (row-level security still applies); held through membership without INHERIT; effective only after SET ROLE pg_read_all_data
  database  predefined_role       pg_write_all_data                               etl_svc (login)         USAGE, INSERT, UPDATE, DELETE   etl_svc → pg_write_all_data              -- pg_write_all_data: INSERT, UPDATE and DELETE on all tables, views and sequences and USAGE on all schemas, whatever the object privileges say (row-level security still applies)
```

## 12. One role: `--role` (its own rows and the inherited ones, at every level)

```
$ ./pg_perms_inventory.sh --server 127.0.0.1:55432 --db orders --role app_user --with-public -o samples
2026-12-03 12:58:01 [INFO] server 127.0.0.1:55432 (port from --server HOST:PORT)
2026-12-03 12:58:01 [INFO] auth: .pgpass / PGPASSWORD (user secaudit_ro)
2026-12-03 12:58:01 [INFO] connected: PostgreSQL 17.12 (read-only transaction, statement_timeout=30s)
2026-12-03 12:58:01 [INFO] mode: --db orders
2026-12-03 12:58:01 [INFO] databases: 1 checked (orders); not checked: none
2026-12-03 12:58:01 [INFO] role filters: include *; exclude rds*,pg_*; full access roles: rds_superuser; owners_once=yes
2026-12-03 12:58:01 [INFO] schema filters: include *; exclude pg_catalog,information_schema,pg_toast; collapse_same_schema=yes
2026-12-03 12:58:01 [INFO] roles: 23 (13 logins, 10 group roles); PUBLIC grants always included
2026-12-03 12:58:01 [INFO] rows: server 3, database 4, schema 7, object 15, default 3, fdw 4; total 36 (need SET ROLE: 0); grouped by role, object and access path
Output (3 files):
  /home/dba/pg-perms-inventory/samples/pg_perms_127-0-0-1-55432_role-app_user_20261203_125801.csv
  /home/dba/pg-perms-inventory/samples/pg_perms_127-0-0-1-55432_role-app_user_20261203_125801.html
  /home/dba/pg-perms-inventory/samples/pg_perms_127-0-0-1-55432_role-app_user_20261203_125801.txt
$ echo $?
0
```

Without `--with-public` only rows whose grantee is the role are kept; with it the PUBLIC rows (what every role gets) are added. The file names carry the view (`role-app_user`) and the header says `View: role app_user only ...`. The report ([`pg_perms_127-0-0-1-55432_role-app_user_20261203_125801.txt`](samples/pg_perms_127-0-0-1-55432_role-app_user_20261203_125801.txt)) starts:

```
PostgreSQL permissions inventory
Server:      127.0.0.1:55432
PostgreSQL:  PostgreSQL 17.12
Generated:   2026-12-03 12:58:01 IST (2026-12-03 07:28:01 UTC)
Scope:       database orders
View:        role app_user only (its own and inherited rows, and PUBLIC)
Session:     read-only transaction, statement_timeout=30s
Roles:       include *; exclude rds*,pg_*  (memberships in excluded roles are still listed)
Schemas:     include *; exclude pg_catalog,information_schema,pg_toast
Totals:      36 rows; 23 roles (13 logins, 10 groups); 0 need SET ROLE; 1 of 1 databases checked

Databases
```

and holds, among others, these rows (server, database and schema levels; the object, default and foreign-data rows follow them):

```
  server  role_attribute   app_user     app_user (login)  ATTRIBUTES  direct             -- LOGIN=yes; SUPERUSER=no; CREATEROLE=no; CREATEDB=no; REPLICATION=no; BYPASSRLS=no; INHERIT=yes; CONNECTION LIMIT=-1; VALID UNTIL=null
  server  role_membership  app_rw       app_user (login)  MEMBER      direct             -- admin_option=no; inherit_option=yes; set_option=yes
  server  tablespace       orders_data  app_user (login)  CREATE      app_user → app_rw  -- inherited through the membership chain
  database  database              orders                                          app_user (login)  CREATE                          app_user → app_rw              [grantable]  -- inherited through the membership chain
  database  database              orders                                          app_user (login)  ALL                             app_user → app_rw → app_owner  -- full access as a member of the database owner app_owner
  database  database              orders                                          PUBLIC            CONNECT, TEMP                   PUBLIC
  database  role_setting          search_path                                     app_user (login)  SET                             direct                         -- value=orders_schema; role-level setting; applies only in database orders
  schema    schema                =odd                                            app_user (login)  ALL                             app_user → app_rw → app_owner  -- full access as a member of app_owner, the schema owner
  schema    schema                public                                          app_user (login)  ALL                             app_user → app_rw → app_owner  -- full access as a member of app_owner, the schema owner
  schema    schema                public                                          PUBLIC            USAGE                           PUBLIC
  schema    schema                reporting                                       app_user (login)  CREATE, USAGE                   app_user → app_rw              -- inherited through the membership chain
  schema    schema                reporting                                       app_user (login)  ALL                             app_user → app_rw → app_owner  -- full access as a member of app_owner, the schema owner
```

A NOINHERIT login (`--role report_user`): everything it holds through `app_ro` is marked not effective, and needs SET ROLE:

```
  database  predefined_role  pg_read_all_data         report_user (login)  USAGE, SELECT  report_user → app_ro → pg_read_all_data  [not effective]  [needs SET ROLE]  -- pg_read_all_data: SELECT on all tables, views and sequences and USAGE on all schemas, whatever the object privileges say (row-level security still applies); held through membership without INHERIT; effective only after SET ROLE pg_read_all_data
  schema    schema           =odd                     report_user (login)  USAGE          report_user → app_ro                     [not effective]  [needs SET ROLE]  -- held through membership without INHERIT; effective only after SET ROLE app_ro
  schema    schema           reporting                report_user (login)  USAGE          report_user → app_ro                     [not effective]  [needs SET ROLE]  -- held through membership without INHERIT; effective only after SET ROLE app_ro
  object    table            =odd.<i>t</i>            report_user (login)  SELECT         report_user → app_ro                     [not effective]  [needs SET ROLE]  -- held through membership without INHERIT; effective only after SET ROLE app_ro
  object    table            public.all tables (3)    report_user (login)  SELECT         report_user → app_ro                     [not effective]  [needs SET ROLE]  -- held through membership without INHERIT; effective only after SET ROLE app_ro; same privileges on all 3 tables in public (customers, order_items, orders)
  object    sequence         public.customers_id_seq  report_user (login)  SELECT         report_user → app_ro                     [not effective]  [needs SET ROLE]  -- held through membership without INHERIT; effective only after SET ROLE app_ro
  object    view             reporting.daily_sales    report_user (login)  SELECT         report_user → app_ro                     [not effective]  [needs SET ROLE]  -- held through membership without INHERIT; effective only after SET ROLE app_ro
  object    matview          reporting.monthly_sales  report_user (login)  SELECT         report_user → app_ro                     [not effective]  [needs SET ROLE]  -- held through membership without INHERIT; effective only after SET ROLE app_ro
  object    table            scratch_tmp.junk         report_user (login)  SELECT         report_user → app_ro                     [not effective]  [needs SET ROLE]  -- held through membership without INHERIT; effective only after SET ROLE app_ro
  default   table            reporting.(default)      report_user (login)  SELECT         report_user → app_ro                     [not effective]  [needs SET ROLE]  -- future tables in reporting created by app_owner; held through membership without INHERIT; effective only after SET ROLE app_ro
```

![the role view in HTML](samples/report-role.png)

## 13. Who can reach an object: `--object`

`--object DB.SCHEMA.OBJECT`, `SCHEMA.OBJECT` (with `--db` or `--all-dbs`) or `SCHEMA`. Every role that can reach the object, and how: direct grants, group chains, PUBLIC, the owner and the members of the owner, superusers and `rds_superuser` members, predefined roles, column-level grants and row-level security policies. For the way in, the report also holds the database `CONNECT` rows, the schema rows and the database-level full-access rows.

```
$ ./pg_perms_inventory.sh --server 127.0.0.1:55432 --object orders.public.orders -o samples
2026-12-03 12:58:02 [INFO] server 127.0.0.1:55432 (port from --server HOST:PORT)
2026-12-03 12:58:02 [INFO] auth: .pgpass / PGPASSWORD (user secaudit_ro)
2026-12-03 12:58:02 [INFO] connected: PostgreSQL 17.12 (read-only transaction, statement_timeout=30s)
2026-12-03 12:58:02 [INFO] mode: --db orders
2026-12-03 12:58:02 [INFO] databases: 1 checked (orders); not checked: none
2026-12-03 12:58:02 [INFO] role filters: include *; exclude rds*,pg_*; full access roles: rds_superuser; owners_once=yes
2026-12-03 12:58:02 [INFO] schema filters: include *; exclude pg_catalog,information_schema,pg_toast; collapse_same_schema=yes
2026-12-03 12:58:02 [INFO] roles: 23 (13 logins, 10 group roles); PUBLIC grants always included
2026-12-03 12:58:02 [INFO] rows: server 0, database 12, schema 5, object 19, default 0, fdw 0; total 36 (need SET ROLE: 6); grouped by role, object and access path
Output (3 files):
  /home/dba/pg-perms-inventory/samples/pg_perms_127-0-0-1-55432_object-orders-public-orders_20261203_125802.csv
  /home/dba/pg-perms-inventory/samples/pg_perms_127-0-0-1-55432_object-orders-public-orders_20261203_125802.html
  /home/dba/pg-perms-inventory/samples/pg_perms_127-0-0-1-55432_object-orders-public-orders_20261203_125802.txt
$ echo $?
0
```

([`pg_perms_127-0-0-1-55432_object-orders-public-orders_20261203_125802.txt`](samples/pg_perms_127-0-0-1-55432_object-orders-public-orders_20261203_125802.txt))

```
PostgreSQL permissions inventory
Server:      127.0.0.1:55432
PostgreSQL:  PostgreSQL 17.12
Generated:   2026-12-03 12:58:02 IST (2026-12-03 07:28:02 UTC)
Scope:       database orders
View:        reverse lookup of orders.public.orders: every role that can reach it and how
Session:     read-only transaction, statement_timeout=30s
Roles:       include *; exclude rds*,pg_*  (memberships in excluded roles are still listed)
Schemas:     include *; exclude pg_catalog,information_schema,pg_toast
Totals:      36 rows; 23 roles (13 logins, 10 groups); 6 need SET ROLE; 1 of 1 databases checked


  database  database         orders             app_owner (group)       OWNER                           direct                                   -- database owner; implicit full access on this database
  database  database         orders             app_rw (group)          ALL                             app_rw → app_owner                       -- full access as a member of the database owner app_owner
  database  database         orders             app_user (login)        ALL                             app_user → app_rw → app_owner            -- full access as a member of the database owner app_owner
  database  database         orders             dba_manideep (login)    ALL                             dba_manideep → app_rw → app_owner        -- full access as a member of the database owner app_owner
  database  database         orders             dba_manideep (login)    ALL                             dba_manideep → rds_superuser             [grantable]  -- full access as a member of rds_superuser (full_access_roles)
  database  database         orders             postgres (login)        ALL                             direct                                   [grantable]  -- superuser: implicit full access; not repeated on schemas or objects
  database  database         orders             secaudit_super (login)  ALL                             direct                                   [grantable]  -- superuser: implicit full access; not repeated on schemas or objects
  database  database         orders             PUBLIC                  CONNECT                         PUBLIC
  database  predefined_role  pg_read_all_data   app_ro (group)          USAGE, SELECT                   app_ro → pg_read_all_data                -- pg_read_all_data: SELECT on all tables, views and sequences and USAGE on all schemas, whatever the object privileges say (row-level security still applies)
  database  predefined_role  pg_read_all_data   etl_svc (login)         USAGE, SELECT                   etl_svc → app_ro → pg_read_all_data      [not effective]  [needs SET ROLE]  -- pg_read_all_data: SELECT on all tables, views and sequences and USAGE on all schemas, whatever the object privileges say (row-level security still applies); held through membership without INHERIT; effective only after SET ROLE pg_read_all_data
  database  predefined_role  pg_read_all_data   report_user (login)     USAGE, SELECT                   report_user → app_ro → pg_read_all_data  [not effective]  [needs SET ROLE]  -- pg_read_all_data: SELECT on all tables, views and sequences and USAGE on all schemas, whatever the object privileges say (row-level security still applies); held through membership without INHERIT; effective only after SET ROLE pg_read_all_data
  database  predefined_role  pg_write_all_data  etl_svc (login)         USAGE, INSERT, UPDATE, DELETE   etl_svc → pg_write_all_data              -- pg_write_all_data: INSERT, UPDATE and DELETE on all tables, views and sequences and USAGE on all schemas, whatever the object privileges say (row-level security still applies)
  schema    schema           public             app_owner (group)       OWNER                           direct                                   -- schema owner; implicit USAGE and CREATE on this schema; owned by pg_database_owner, which is the database owner
  schema    schema           public             app_rw (group)          ALL                             app_rw → app_owner                       -- full access as a member of app_owner, the schema owner
  schema    schema           public             app_user (login)        ALL                             app_user → app_rw → app_owner            -- full access as a member of app_owner, the schema owner
  schema    schema           public             dba_manideep (login)    ALL                             dba_manideep → app_rw → app_owner        -- full access as a member of app_owner, the schema owner
  schema    schema           public             PUBLIC                  USAGE                           PUBLIC
  object    table            public.orders      app_owner (group)       OWNER                           direct                                   -- object owner; implicit full access
  object    table            public.orders      app_ro (group)          SELECT                          direct
  object    table            public.orders      app_rw (group)          SELECT, INSERT, UPDATE, DELETE  direct
  object    table            public.orders      app_rw (group)          ALL                             app_rw → app_owner                       -- full access as a member of app_owner, the owner of this object
  object    table            public.orders      app_user (login)        SELECT                          direct
  object    table            public.orders      app_user (login)        SELECT, INSERT, UPDATE, DELETE  app_user → app_rw                        -- inherited through the membership chain
  object    table            public.orders      app_user (login)        ALL                             app_user → app_rw → app_owner            -- full access as a member of app_owner, the owner of this object
  object    table            public.orders      chain_a (login)         SELECT                          chain_a → chain_b → chain_c              [not effective]  [needs SET ROLE]  -- held through membership without INHERIT; effective only after SET ROLE chain_c
  object    table            public.orders      chain_b (group)         SELECT                          chain_b → chain_c                        [not effective]  [needs SET ROLE]  -- held through membership without INHERIT; effective only after SET ROLE chain_c
  object    table            public.orders      chain_c (group)         SELECT                          direct
  object    table            public.orders      dba_manideep (login)    SELECT, INSERT, UPDATE, DELETE  dba_manideep → app_rw                    -- inherited through the membership chain
  object    table            public.orders      dba_manideep (login)    ALL                             dba_manideep → app_rw → app_owner        -- full access as a member of app_owner, the owner of this object
  object    table            public.orders      etl_svc (login)         SELECT, INSERT, UPDATE, DELETE  direct
  object    table            public.orders      etl_svc (login)         SELECT                          etl_svc → app_ro                         [not effective]  [needs SET ROLE]  -- held through membership without INHERIT; effective only after SET ROLE app_ro
  object    table            public.orders      report_user (login)     SELECT                          report_user → app_ro                     [not effective]  [needs SET ROLE]  -- held through membership without INHERIT; effective only after SET ROLE app_ro
  object    rls_policy       public.orders      app_rw (group)          UPDATE                          direct                                   -- policy orders_no_zero (restrictive); USING ((id > 0)); RLS enabled on public.orders; forced: the table owner is subject to it too
  object    rls_policy       public.orders      app_user (login)        UPDATE                          app_user → app_rw                        -- policy orders_no_zero (restrictive); USING ((id > 0)); RLS enabled on public.orders; forced: the table owner is subject to it too; inherited through the membership chain
  object    rls_policy       public.orders      dba_manideep (login)    UPDATE                          dba_manideep → app_rw                    -- policy orders_no_zero (restrictive); USING ((id > 0)); RLS enabled on public.orders; forced: the table owner is subject to it too; inherited through the membership chain
  object    rls_policy       public.orders      PUBLIC                  SELECT                          PUBLIC                                   -- policy orders_read_all (permissive); USING (true); RLS enabled on public.orders; forced: the table owner is subject to it too


```

![reverse lookup of orders.public.orders](samples/report-object-lookup.png)

A table with column grants and a policy ([`pg_perms_127-0-0-1-55432_object-orders-public-customers_20261203_125804.txt`](samples/pg_perms_127-0-0-1-55432_object-orders-public-customers_20261203_125804.txt)): the columns are listed as `public.customers (ssn)`, the policy with its expressions and whether RLS is enabled and forced:

```
  object    table            public.customers         app_owner (group)       OWNER                           direct                                   -- object owner; implicit full access
  object    table            public.customers         app_ro (group)          SELECT                          direct
  object    table            public.customers         app_rw (group)          SELECT, INSERT, UPDATE, DELETE  direct
  object    table            public.customers         app_rw (group)          ALL                             app_rw → app_owner                       -- full access as a member of app_owner, the owner of this object
  object    table            public.customers         app_user (login)        SELECT, INSERT, UPDATE, DELETE  app_user → app_rw                        -- inherited through the membership chain
  object    table            public.customers         app_user (login)        ALL                             app_user → app_rw → app_owner            -- full access as a member of app_owner, the owner of this object
  object    table            public.customers         dba_manideep (login)    SELECT, INSERT, UPDATE, DELETE  dba_manideep → app_rw                    -- inherited through the membership chain
  object    table            public.customers         dba_manideep (login)    ALL                             dba_manideep → app_rw → app_owner        -- full access as a member of app_owner, the owner of this object
  object    table            public.customers         etl_svc (login)         SELECT, INSERT, UPDATE          direct
  object    table            public.customers         etl_svc (login)         SELECT                          etl_svc → app_ro                         [not effective]  [needs SET ROLE]  -- held through membership without INHERIT; effective only after SET ROLE app_ro
  object    table            public.customers         report_user (login)     SELECT                          report_user → app_ro                     [not effective]  [needs SET ROLE]  -- held through membership without INHERIT; effective only after SET ROLE app_ro
  object    column           public.customers (name)  etl_svc (login)         UPDATE                          direct
  object    column           public.customers (ssn)   dba_manideep (login)    SELECT                          direct
  object    rls_policy       public.customers         app_rw (group)          ALL                             direct                                   -- policy customers_by_tenant (permissive); USING ((tenant_id = (current_setting('app.tenant_id'::text, true))::integer)); RLS enabled on public.customers; not forced: the table owner bypasses it
  object    rls_policy       public.customers         app_user (login)        ALL                             app_user → app_rw                        -- policy customers_by_tenant (permissive); USING ((tenant_id = (current_setting('app.tenant_id'::text, true))::integer)); RLS enabled on public.customers; not forced: the table owner bypasses it; inherited through the membership chain
  object    rls_policy       public.customers         dba_manideep (login)    ALL                             dba_manideep → app_rw                    -- policy customers_by_tenant (permissive); USING ((tenant_id = (current_setting('app.tenant_id'::text, true))::integer)); RLS enabled on public.customers; not forced: the table owner bypasses it; inherited through the membership chain
```

`--role` and `--object` can be combined: one role's access to one object.

### Errors: clear message, exit code 1, nothing written

```
$ ./pg_perms_inventory.sh --server 127.0.0.1:55432 --db orders --object public.nosuch_table
pg_perms_inventory.sh: --object public.nosuch_table: no table, view, sequence, function, type or foreign table named nosuch_table in schema public
$ echo $?
1
$ ./pg_perms_inventory.sh --server 127.0.0.1:55432 --db orders --object pg_catalog.pg_class
pg_perms_inventory.sh: --object pg_catalog.pg_class: schema pg_catalog was not found in any checked database (the settings file hides this schema: schema_exclude)
$ echo $?
1
$ ./pg_perms_inventory.sh --server 127.0.0.1:55432 --db orders --role ghost
pg_perms_inventory.sh: role ghost does not exist on 127.0.0.1:55432
$ echo $?
1
$ ./pg_perms_inventory.sh --server 127.0.0.1:55432 --db orders --role rds_decoy
pg_perms_inventory.sh: role rds_decoy is hidden by role_include / role_exclude in the settings file, so it is never listed
$ echo $?
1
$ ./pg_perms_inventory.sh --server 127.0.0.1:55432 --db orders --object a.b.c.d
pg_perms_inventory.sh: --object 'a.b.c.d': too many parts (use DB.SCHEMA.OBJECT, SCHEMA.OBJECT or SCHEMA; quote a name that holds a dot)
$ echo $?
1
$ ./pg_perms_inventory.sh --server 127.0.0.1:55432 --object reporting.nosuch.orders
pg_perms_inventory.sh: --object reporting.nosuch.orders: database reporting could not be checked (permission denied for database "reporting")
$ echo $?
1
```

## 14. Several servers: `--servers-file`

`servers.txt`: one `HOST` or `HOST:PORT` per line, comments allowed:

```
# production-like test servers
127.0.0.1:55432
127.0.0.1:55433
127.0.0.1:55439   # down
```

```
$ ./pg_perms_inventory.sh --servers-file servers.txt --all-dbs -o samples
2026-12-03 12:58:05 [INFO] ---- server 1 of 3: 127.0.0.1:55432
2026-12-03 12:58:05 [INFO] server 127.0.0.1:55432 (port from the servers file (HOST:PORT))
2026-12-03 12:58:05 [INFO] auth: .pgpass / PGPASSWORD (user secaudit_ro)
2026-12-03 12:58:05 [INFO] connected: PostgreSQL 17.12 (read-only transaction, statement_timeout=30s)
2026-12-03 12:58:05 [INFO] mode: --all-dbs
2026-12-03 12:58:05 [INFO] databases: 3 checked (billing, orders, postgres); not checked: parked (the database does not allow connections (datallowconn is off)); reporting (permission denied for database "reporting")
2026-12-03 12:58:05 [INFO] role filters: include *; exclude rds*,pg_*; full access roles: rds_superuser; owners_once=yes
2026-12-03 12:58:05 [INFO] schema filters: include *; exclude pg_catalog,information_schema,pg_toast; collapse_same_schema=yes
2026-12-03 12:58:05 [INFO] roles: 23 (13 logins, 10 group roles); PUBLIC grants always included
2026-12-03 12:58:05 [INFO] rows: server 46, database 54, schema 43, object 75, default 10, fdw 20; total 248 (need SET ROLE: 28); grouped by role, object and access path
2026-12-03 12:58:05 [WARN] some databases could not be checked: parked (the database does not allow connections (datallowconn is off)); reporting (permission denied for database "reporting")
2026-12-03 12:58:05 [INFO] ---- server 2 of 3: 127.0.0.1:55433
2026-12-03 12:58:05 [INFO] server 127.0.0.1:55433 (port from the servers file (HOST:PORT))
2026-12-03 12:58:05 [INFO] auth: .pgpass / PGPASSWORD (user secaudit_ro)
2026-12-03 12:58:05 [INFO] connected: PostgreSQL 17.12 (read-only transaction, statement_timeout=30s)
2026-12-03 12:58:05 [INFO] mode: --all-dbs
2026-12-03 12:58:06 [INFO] databases: 3 checked (billing, orders, postgres); not checked: parked (the database does not allow connections (datallowconn is off)); reporting (permission denied for database "reporting")
2026-12-03 12:58:06 [INFO] role filters: include *; exclude rds*,pg_*; full access roles: rds_superuser; owners_once=yes
2026-12-03 12:58:06 [INFO] schema filters: include *; exclude pg_catalog,information_schema,pg_toast; collapse_same_schema=yes
2026-12-03 12:58:06 [INFO] roles: 23 (13 logins, 10 group roles); PUBLIC grants always included
2026-12-03 12:58:06 [INFO] rows: server 46, database 54, schema 43, object 75, default 10, fdw 20; total 248 (need SET ROLE: 28); grouped by role, object and access path
2026-12-03 12:58:06 [WARN] some databases could not be checked: parked (the database does not allow connections (datallowconn is off)); reporting (permission denied for database "reporting")
2026-12-03 12:58:06 [INFO] ---- server 3 of 3: 127.0.0.1:55439
2026-12-03 12:58:06 [INFO] server 127.0.0.1:55439 (port from the servers file (HOST:PORT))
2026-12-03 12:58:06 [INFO] auth: .pgpass / PGPASSWORD (user secaudit_ro)
pg_perms_inventory.sh: cannot read the catalogs of 127.0.0.1:55439 (database postgres) as secaudit_ro: psql: error: connection to server at "127.0.0.1", port 55439 failed: Connection refused
2026-12-03 12:58:06 [WARN] server 127.0.0.1:55439 could not be read (exit code 3): cannot read the catalogs of 127.0.0.1:55439 (database postgres) as secaudit_ro: psql: error: connection to server at "127.0.0.1", port 55439 failed: Connection refused
2026-12-03 12:58:06 [INFO] servers: 2 read, 1 not read; rows 496; combined report written
2026-12-03 12:58:06 [WARN] 1 of 3 servers could not be read: 127.0.0.1:55439 (cannot read the catalogs of 127.0.0.1:55439 (database postgres) as secaudit_ro: psql: error: connection to server at "127.0.0.1", port 55439 failed: Connection refused)
2026-12-03 12:58:06 [WARN] exit code 6: at least one server could not be read
Output (6 per-server files, 3 combined):
  /home/dba/pg-perms-inventory/samples/pg_perms_127-0-0-1-55432_20261203_125805.csv
  /home/dba/pg-perms-inventory/samples/pg_perms_127-0-0-1-55432_20261203_125805.html
  /home/dba/pg-perms-inventory/samples/pg_perms_127-0-0-1-55432_20261203_125805.txt
  /home/dba/pg-perms-inventory/samples/pg_perms_127-0-0-1-55433_20261203_125806.csv
  /home/dba/pg-perms-inventory/samples/pg_perms_127-0-0-1-55433_20261203_125806.html
  /home/dba/pg-perms-inventory/samples/pg_perms_127-0-0-1-55433_20261203_125806.txt
  /home/dba/pg-perms-inventory/samples/pg_perms_combined_20261203_125806.csv
  /home/dba/pg-perms-inventory/samples/pg_perms_combined_20261203_125806.html
  /home/dba/pg-perms-inventory/samples/pg_perms_combined_20261203_125806.txt
$ echo $?
6
```

One report per server, plus the combined report (`pg_perms_combined_*`; only the combined files of this run are kept in [samples/](samples/)). The server that could not be read is listed as UNREACHABLE and the exit code is 6 (6 wins over 5). The combined text report ([`pg_perms_combined_20261203_125806.txt`](samples/pg_perms_combined_20261203_125806.txt)) starts:

```
PostgreSQL permissions inventory
Server:      3 servers: 127.0.0.1:55432, 127.0.0.1:55433, 127.0.0.1:55439
PostgreSQL:  several servers (see Servers)
Generated:   2026-12-03 12:58:05 IST (2026-12-03 07:28:06 UTC)
Scope:       3 servers, 6 of 10 databases checked
Session:     read-only transaction, statement_timeout=30s
Roles:       include *; exclude rds*,pg_*  (memberships in excluded roles are still listed)
Schemas:     include *; exclude pg_catalog,information_schema,pg_toast
Totals:      496 rows; 46 roles (26 logins, 20 groups); 56 need SET ROLE; 6 of 10 databases checked

Servers
  SERVER           STATUS       VERSION           ROWS  NOTE
  127.0.0.1:55432  ok           PostgreSQL 17.12  248   2 of 5 databases not checked
  127.0.0.1:55433  ok           PostgreSQL 17.12  248   2 of 5 databases not checked
  127.0.0.1:55439  UNREACHABLE                    0     cannot read the catalogs of 127.0.0.1:55439 (database postgres) as secaudit_ro: psql: error: connection to server at "127.0.0.1", port 55439 failed: Connection refused

Databases
  DATABASE                   OWNER          ROLES  STATUS       WHO CAN CONNECT
  127.0.0.1:55432 billing    billing_owner  7      checked      app_ro, app_rw, billing_app, billing_owner, etl_svc, postgres, secaudit_ro, secaudit_super (no PUBLIC)
  127.0.0.1:55432 orders     app_owner      13     checked      PUBLIC (all roles)
  127.0.0.1:55432 parked     postgres       13     NOT CHECKED  PUBLIC (all roles)  [the database does not allow connections (datallowconn is off)]
  127.0.0.1:55432 postgres   postgres       13     checked      PUBLIC (all roles)
  127.0.0.1:55432 reporting  report_owner   4      NOT CHECKED  postgres, report_owner, report_user, secaudit_super (no PUBLIC)  [permission denied for database "reporting"]
```

In the combined CSV the `server` and `port` columns tell the rows apart; in the text and HTML reports the server is written in front of the database name.

![the combined report](samples/report-multi-server.png)

## 15. E-mail: `--email`

Settings (`pg_perms_inventory.conf`):

```
email = yes
alert_emails = dba@example.com, security@example.com
alert_from = pg-perms@example.com
mail_command = /usr/sbin/sendmail
```

```
$ ./pg_perms_inventory.sh --server 127.0.0.1:55432 --db orders --formats csv,txt -o /tmp/perms
2026-12-03 12:58:47 [INFO] e-mail sent to dba@example.com, security@example.com
Output (2 files):
  /tmp/perms/pg_perms_127-0-0-1-55432_20261203_125847.csv
  /tmp/perms/pg_perms_127-0-0-1-55432_20261203_125847.txt
$ echo $?
0
```

The message the mail program was given (here a stand-in `sendmail` that saves the message, so nothing left the box). With `sendmail` the reports are attached; `mail` and `mailx` get the text only, as `mail -s SUBJECT [-r FROM] RECIPIENTS`:

```
From: pg-perms@example.com
To: dba@example.com,security@example.com
Subject: [pg-perms-inventory] 127.0.0.1:55432: 190 rows
MIME-Version: 1.0
Content-Type: multipart/mixed; boundary="pgperms-BOUNDARY"

--pgperms-BOUNDARY
Content-Type: text/plain; charset=UTF-8
Content-Transfer-Encoding: 8bit

PostgreSQL permissions inventory
Server:      127.0.0.1:55432
Rows:        190 (server 46, database 16, schema 31, object 67, default 10, fdw 20)
Need SET ROLE: 22
Databases:   1 of 1 checked

Reports:
  /tmp/perms/pg_perms_127-0-0-1-55432_20261203_125847.csv
  /tmp/perms/pg_perms_127-0-0-1-55432_20261203_125847.txt

Sent by pg_perms_inventory.sh 0.1.0 (read-only inventory; no password or secret value is in the reports).
[... the reports follow as base64 attachments ...]
```

When the mail cannot be sent the reports stay, a warning is printed and the exit code is 7 (7 wins over 6 and 5). `--no-email` turns it off for one run:

```
$ ./pg_perms_inventory.sh --conf mail.conf --server 127.0.0.1:55432 --db orders --formats csv -o /tmp/perms
2026-12-03 12:58:47 [WARN] e-mail NOT sent: /usr/sbin/sendmail failed: relay refused
Output (1 file):
  /tmp/perms/pg_perms_127-0-0-1-55432_20261203_125847.csv
$ echo $?
7
```

## 16. Exit codes

| Code | When |
|---|---|
| 0 | done |
| 1 | usage error, or an unknown role, database, schema or object |
| 2 | problem in the settings file or the servers file |
| 3 | cannot connect or query (single server) |
| 4 | cannot write the output |
| 5 | reports written, some databases not checked |
| 6 | reports written, at least one server could not be read |
| 7 | reports written, the e-mail could not be sent |

## 17. A level is empty: the log, `checked, 0 objects`, and `--debug`

A checked database that returns no schemas (here because `schema_include = zzz_matches_nothing` matches none of its 5 schemas) is a warning in the log, a `checked, 0 objects` status in the reports, and a `Left out:` line in the text report. Real output:

```
$ ./pg_perms_inventory.sh --server 127.0.0.1:55432 --db orders --conf nomatch.conf
[INFO] server 127.0.0.1:55432 (port from --server HOST:PORT)
[INFO] auth: .pgpass (user secaudit_ro)
[INFO] connected: PostgreSQL 17.12 (read-only transaction, statement_timeout=30s)
[INFO] mode: --db orders
[INFO] database orders: 0 schemas, 0 tables (with views and sequences), 0 functions, 0 types, 1 default-privilege entries, 4 foreign-data objects; 5 schemas left out by schema_include / schema_exclude (=odd, public, reporting, scratch_tmp, warehouse)
[WARN] database orders: checked, but 0 schemas were returned (5 left out by schema_include = zzz_matches_nothing and schema_exclude = pg_catalog,information_schema,pg_toast). Its schema, object, default and foreign-data levels are empty; run with --debug to keep the raw data
[INFO] databases: 1 checked (orders); not checked: none
[INFO] role filters: include *; exclude rds*,pg_*; full access roles: rds_superuser; owners_once=yes
[INFO] schema filters: include zzz_matches_nothing; exclude pg_catalog,information_schema,pg_toast; collapse_same_schema=yes
[INFO] roles: 23 (13 logins, 10 group roles); PUBLIC grants always included
[INFO] rows: server 46, database 16, schema 0, object 1, default 1, fdw 18; total 82 (need SET ROLE: 2); grouped by role, object and access path
[INFO] left out by role_include / role_exclude: 22 rows (server 21, database 1, schema 0, object 0, default 0, fdw 0); set role_exclude empty to see them
[INFO] left out by schema_include / schema_exclude: 5 schemas (see the database lines above)
Output (3 files):
  /home/dba/out_zero/pg_perms_127-0-0-1-55432_20261203_160452.csv
  /home/dba/out_zero/pg_perms_127-0-0-1-55432_20261203_160452.html
  /home/dba/out_zero/pg_perms_127-0-0-1-55432_20261203_160452.txt

# in the text report:
Left out:    22 rows left out by role_include / role_exclude; 5 schemas left out by schema_include / schema_exclude; 1 checked database(s) returned 0 objects
  orders    app_owner  13     checked, 0 objects  PUBLIC (all roles)
```

(The `=odd` schema is one of the fixture's hostile names.) The same run with normal filters, plus `--debug`:

```
$ ./pg_perms_inventory.sh --server 127.0.0.1:55432 --db orders --debug
[INFO] server 127.0.0.1:55432 (port from --server HOST:PORT)
[INFO] auth: .pgpass (user secaudit_ro)
[INFO] connected: PostgreSQL 17.12 (read-only transaction, statement_timeout=30s)
[INFO] mode: --db orders
[INFO] database orders: 5 schemas, 10 tables (with views and sequences), 3 functions, 2 types, 4 default-privilege entries, 5 foreign-data objects
[INFO] databases: 1 checked (orders); not checked: none
[INFO] role filters: include *; exclude rds*,pg_*; full access roles: rds_superuser; owners_once=yes
[INFO] schema filters: include *; exclude pg_catalog,information_schema,pg_toast; collapse_same_schema=yes
[INFO] roles: 23 (13 logins, 10 group roles); PUBLIC grants always included
[INFO] rows: server 46, database 16, schema 31, object 67, default 10, fdw 20; total 190 (need SET ROLE: 22); grouped by role, object and access path
[INFO] left out by role_include / role_exclude: 22 rows (server 21, database 1, schema 0, object 0, default 0, fdw 0); set role_exclude empty to see them
Output (3 files):
  /home/dba/out_dbg/pg_perms_127-0-0-1-55432_20261203_160452.csv
  /home/dba/out_dbg/pg_perms_127-0-0-1-55432_20261203_160452.html
  /home/dba/out_dbg/pg_perms_127-0-0-1-55432_20261203_160452.txt
[INFO] --debug: debug folder: /home/dba/out_dbg/debug_127-0-0-1-55432_20261203_160452 (and /home/dba/out_dbg/debug_127-0-0-1-55432_20261203_160452.tar.gz when tar is installed)
[INFO] --debug: temporary folder kept: /tmp/pg_perms_inventory.Cdnc9G (raw results of this run, secret option values masked; delete it when you are done)

$ ls -l /home/dba/debug_127-0-0-1-55432_20261203_160452/
-rw------- README.txt          -rw------- databases.json     -rw------- db_1_orders.json
-rw------- dbfacts.json        -rw------- facts_counts.json  -rw------- schema_exc.json
-rw------- schema_inc.json     -rw------- scope.json         -rw------- settings.txt
-rw------- status.json         -rw------- summary.json       -rw------- versions.txt
```

`status.json`, `schema_inc.json`, `schema_exc.json` and `versions.txt` from that folder:

```
{"orders":{"checked":true,"reason":""}}
["^.*$"]
["^pg_catalog$","^information_schema$","^pg_toast$"]
script:  pg_perms_inventory.sh 1.1.0
server:  127.0.0.1 port 55432, login secaudit_ro, password from .pgpass (the value is not recorded)
```

Password sources, highest first: `--password`, `PGPASSWORD`, `.pgpass`, IAM. With `--password` and no value the script asks, without echo:

```
$ ./pg_perms_inventory.sh --server HOST --db orders --password
Password for secaudit_ro:
```

## 18. Who is a member of a role: `--members-of`

`--members-of` also lists the roles the chosen role belongs to, with a `Role:` line and a *Roles X belongs to* table before the members, and two more CSV columns at the end (`direction`, `set_role`): see example 20 for output from this version. The output below shows the members part.

Examples 18 and 19 use a second small data set on PostgreSQL 17: a role `app_read` with members that reach it directly, through `dev_team`, `qa_team` and `dba_team`, an `rds_superuser` member, a superuser, a `CREATEROLE` login, a login whose password has expired, a login with `CONNECTION LIMIT 0`, and `alice`, who has a session open while the report runs. `dev_team` holds a grant (`USAGE` on a schema); `dba_team` and `qa_team` hold none. The files are in [samples/](samples/): `*_members-of-app_read_20261208_130237*`.

```
$ ./pg_perms_inventory.sh --server 127.0.0.1:55432 --db orders --members-of app_read -o samples
2026-12-08 13:02:37 [INFO] server 127.0.0.1:55432 (port from --server HOST:PORT)
2026-12-08 13:02:37 [INFO] auth: PGPASSWORD (user secaudit_ro)
2026-12-08 13:02:37 [INFO] connected: PostgreSQL 17.12 (read-only transaction, statement_timeout=30s)
2026-12-08 13:02:37 [INFO] mode: --db orders
2026-12-08 13:02:37 [INFO] database orders: 3 schemas, 2 tables (with views and sequences), 0 functions, 0 types, 0 default-privilege entries, 0 foreign-data objects
2026-12-08 13:02:37 [INFO] databases: 1 checked (orders); not checked: none
2026-12-08 13:02:37 [INFO] role filters: include *; exclude rds*,pg_*; full access roles: rds_superuser; owners_once=yes
2026-12-08 13:02:37 [INFO] schema filters: include *; exclude pg_catalog,information_schema,pg_toast; collapse_same_schema=yes
2026-12-08 13:02:38 [INFO] roles: 17 (13 logins, 4 group roles); PUBLIC grants always included
2026-12-08 13:02:38 [INFO] members of app_read: 13 (10 logins, 3 group roles; 8 direct, 5 only through other roles); 5 risky, 4 with stale flags
2026-12-08 13:02:38 [INFO] 'NOLOGIN group, no grants found' looks only at the database of this run (--db); use --all-dbs to look at every database
Output (3 files):
  /home/dba/pg-perms-inventory/samples/pg_perms_127-0-0-1-55432_members-of-app_read_20261208_130237.csv
  /home/dba/pg-perms-inventory/samples/pg_perms_127-0-0-1-55432_members-of-app_read_20261208_130237.html
  /home/dba/pg-perms-inventory/samples/pg_perms_127-0-0-1-55432_members-of-app_read_20261208_130237.txt
$ echo $?
0
```

The text report has the usual header, a totals line and one row per member. A member who is reached by two routes is one row with the routes joined (`hank` is a member of `app_read` directly and through `dev_team`):

```
PostgreSQL permissions inventory
Server:      127.0.0.1:55432
PostgreSQL:  PostgreSQL 17.12
Generated:   2026-12-08 13:02:37 IST (2026-12-08 07:32:37 UTC)
Scope:       database orders
View:        members of role app_read: everyone who belongs to it, directly or through other roles
Session:     read-only transaction, statement_timeout=30s
Roles:       include *; exclude rds*,pg_*  (memberships in excluded roles are still listed)
Schemas:     include *; exclude pg_catalog,information_schema,pg_toast
Totals:      13 members of app_read (10 logins, 3 groups; 8 direct, 5 only through other roles); 5 risky; 4 with stale flags; 1 of 1 databases checked

Members of app_read
  MEMBER             HOW IT GOT IN           CAN LOG IN  INHERITS WITHOUT SET ROLE  ADMIN OPTION                        CONNECTED NOW  RISKY                                                 STALE
  app_owner (login)  direct                  yes         yes                        no                                  no             [RISK: rds_superuser member]                          -
  bob (login)        direct                  yes         yes                        no                                  no             -                                                     [STALE: password expired 2026-10-31]
  carol (login)      direct                  yes         yes                        no                                  no             -                                                     [STALE: connection limit 0]
  dba_team (group)   direct                  no          yes                        no                                  -              [RISK: rds_superuser member]                          [STALE: NOLOGIN group, 2 members, no grants found]
  dev_team (group)   direct                  no          yes                        no                                  -              -                                                     -
  frank (login)      direct (no INHERIT)     yes         no                         yes                                 no             [RISK: CREATEROLE]                                    -
  grace (login)      direct (no INHERIT)     yes         no                         no                                  no             -                                                     -
  hank (login)       direct; via dev_team    yes         yes                        no                                  no             -                                                     -
  alice (login)      via dev_team            yes         yes                        no                                  yes            -                                                     -
  erin (login)       via dba_team            yes         yes                        no                                  no             [RISK: rds_superuser member via dba_team]             -
  qa_team (group)    via dev_team            no          yes                        no                                  -              -                                                     [STALE: NOLOGIN group, 1 member, no grants found]
  root_ops (login)   via dba_team            yes         yes                        yes (superuser can grant any role)  no             [RISK: SUPERUSER; rds_superuser member via dba_team]  -
  dave (login)       via qa_team → dev_team  yes         yes                        no                                  no             -                                                     -
```

How to read it:

* **HOW IT GOT IN**: `direct`, or `via` the roles in between (`dave` belongs to `qa_team`, which belongs to `dev_team`, which belongs to `app_read`). `(no INHERIT)` / `(no SET)` say what that membership does not allow. **INHERITS WITHOUT SET ROLE** is `yes` when the member uses the role's privileges at once, on every route.
* **ADMIN OPTION**: the member can grant the role to others. A superuser can always do that, and the note says so.
* **CONNECTED NOW**: a session of that login in `pg_stat_activity` when the report ran; the report's own session does not count. PostgreSQL keeps no last-login time, so this is a snapshot, not "never used". A login that is not allowed to see other sessions (it needs `pg_read_all_stats`, or superuser) gets `unknown`, and the log says so. Groups show `-`.
* **RISKY** is `SUPERUSER`, membership of a `full_access_roles` role (`rds_superuser`) directly or through other roles, or an attribute from `risky_attributes` (default `CREATEROLE`) that the member has or can reach with `SET ROLE`. A membership that does not allow `SET ROLE` does not pass a role attribute on, so it is not flagged.
* **STALE** is `password expired DATE`, `connection limit 0`, or `NOLOGIN group, N members, no grants found`: a group that cannot log in, has members and holds no privilege of its own (it owns nothing and is granted nothing) in the databases of this run. `dev_team` also has members and cannot log in, but it holds a grant, so it is not flagged. With `--db` only that database is read: use `--all-dbs` before you act on this flag.

The CSV has one row per member and the membership chain of every route, in the same Excel-safe form as the other CSV files (`="..."` around a value Excel would change; a UTF-8 byte-order mark first; no banner above the header):

```
"server","port","role","member","member_type","can_login","how_it_got_in","membership_chain","inherits_without_set_role","admin_option","connected_now","risky_flags","stale_flags","collected_at"
"=""127.0.0.1""","=""55432""","app_read","app_owner","login","yes","direct","app_owner → app_read","yes","no","no","rds_superuser member","","=""2026-12-08 13:02:37 IST"""
"=""127.0.0.1""","=""55432""","app_read","dba_team","group","no","direct","dba_team → app_read","yes","no","","rds_superuser member","NOLOGIN group, 2 members, no grants found","=""2026-12-08 13:02:37 IST"""
"=""127.0.0.1""","=""55432""","app_read","hank","login","yes","direct; via dev_team","hank → app_read; hank → dev_team → app_read","yes","no","no","","","=""2026-12-08 13:02:37 IST"""
```

Columns: `server, port, role, member, member_type, can_login, how_it_got_in, membership_chain, inherits_without_set_role, admin_option, connected_now, risky_flags, stale_flags, collected_at`.

The role may be one that `role_exclude` hides. This is the quick answer to "who has `rds_superuser`?"; members that `role_exclude` hides (`rdsadmin`) stay out of the list:

```
$ ./pg_perms_inventory.sh --server 127.0.0.1:55432 --db orders --members-of rds_superuser -o samples
...
Totals:      4 members of rds_superuser (3 logins, 1 groups; 2 direct, 2 only through other roles); 4 risky; 1 with stale flags; 1 of 1 databases checked

Members of rds_superuser
  MEMBER             HOW IT GOT IN  CAN LOG IN  INHERITS WITHOUT SET ROLE  ADMIN OPTION                        CONNECTED NOW  RISKY                                                 STALE
  app_owner (login)  direct         yes         yes                        no                                  no             [RISK: rds_superuser member]                          -
  dba_team (group)   direct         no          yes                        no                                  -              [RISK: rds_superuser member]                          [STALE: NOLOGIN group, 2 members, no grants found]
  erin (login)       via dba_team   yes         yes                        no                                  no             [RISK: rds_superuser member via dba_team]             -
  root_ops (login)   via dba_team   yes         yes                        yes (superuser can grant any role)  no             [RISK: SUPERUSER; rds_superuser member via dba_team]  -
```

A login without `pg_read_all_stats` still works; the column says `unknown` instead of a wrong `no`:

```
$ PGPASSWORD=... ./pg_perms_inventory.sh --server 127.0.0.1:55432 --db orders -u secaudit_basic --members-of dev_team -o samples
2026-12-08 13:02:39 [INFO] members of dev_team: 4 (3 logins, 1 group roles; 3 direct, 1 only through other roles); 0 risky, 1 with stale flags
2026-12-08 13:02:39 [INFO] connected now: unknown, because secaudit_basic cannot see other sessions (it needs pg_read_all_stats or superuser)
...
Totals:      4 members of dev_team (3 logins, 1 groups; 3 direct, 1 only through other roles); 0 risky; 1 with stale flags; 1 of 1 databases checked

Members of dev_team
  MEMBER           HOW IT GOT IN  CAN LOG IN  INHERITS WITHOUT SET ROLE  ADMIN OPTION  CONNECTED NOW  RISKY  STALE
  alice (login)    direct         yes         yes                        no            unknown        -      -
  hank (login)     direct         yes         yes                        no            unknown        -      -
  qa_team (group)  direct         no          yes                        no            -              -      [STALE: NOLOGIN group, 1 member, no grants found]
  dave (login)     via qa_team    yes         yes                        no            unknown        -      -
```

Errors: exit **1**, nothing written.

```
$ ./pg_perms_inventory.sh --server 127.0.0.1:55432 --db orders --members-of nobody
pg_perms_inventory.sh: role nobody does not exist on 127.0.0.1:55432
$ ./pg_perms_inventory.sh --server 127.0.0.1:55432 --db orders --members-of app_read --role alice
pg_perms_inventory.sh: --members-of is a view of its own: use it without --role or --object
```

`--members-of` works on one server at a time: with `--servers-file` it stops with exit 1 and says so (the combined report has no members view).

![HTML members page of app_read](samples/report-members-of.png)

## 19. Members inside the full report: the arrow on a role's server row

In the full report (HTML) the arrow &#9656; is on each role's own server row (`role_attribute`) and nowhere else. A click opens one panel right under that row with **Roles X belongs to** and **Members of X** (whichever apply), with the same columns as in example 18 and 20. Click it again, open another role, or change a filter and it closes. A role name anywhere else (the Grantee column, the role memberships, the names inside a panel) is a plain link: it takes you to that role's server row, clears a filter that hides it, and opens the panel. Nothing else on the page changes: there is no new screen and no extra box, and the CSV and text reports are the same as before.

```
$ ./pg_perms_inventory.sh --server 127.0.0.1:55432 --db orders -o samples
```

![Full HTML report with the members of app_read open under its row](samples/report-members-expanded.png)

The arrow and the links are buttons, so they also work with the keyboard (Tab, Enter), and the page still opens with no connection and no external file. The combined report of a several-server run has no panels (it would need a different list for every server).

The page carries the rows as data and draws 500 rows at a time as you scroll, so large reports open fast. Measured through the script on a test server (one database, 20 schemas of 2,000 tables, 557 roles):

| Rows | HTML run (whole script) | HTML file | Opens in Chrome | Before: run, file, opens |
|---|---|---|---|---|
| 31,287 | 15 s | 2.5 MB | 0.3 s | 84 s, 17.9 MB, 19 s |
| 61,457 | 31 s | 4.5 MB | 0.4 s | 408 s, 34.6 MB, 66 s |
| 302,819 | 149 s (16 s of it for the HTML) | 20.3 MB | 0.8 s | more than 17 minutes (stopped), the browser ran out of memory |

After 20,000 drawn rows, scrolling stops adding rows by itself: the line under the table says how many are drawn, with a *Show 500 more* button; the filters always search all the rows.

## 20. The other way: the roles a login belongs to (`--members-of` a login or a role in the middle)

Example 20 uses another test server (PostgreSQL 16, port 55540): `carol` is in `app_admin`, which is in `app_write`, which is in `app_read`; `dba_manideep` is in `app_rw` (with ADMIN OPTION) and in `rds_superuser`.

A login: the roles it belongs to, directly or through other roles. `Members of carol` is empty (a login usually has no members).

```
$ ./pg_perms_inventory.sh --server 127.0.0.1:55540 --db orders --members-of carol -o out
2026-12-08 18:00:04 [INFO] server 127.0.0.1:55540 (port from --server HOST:PORT)
2026-12-08 18:00:04 [INFO] auth: .pgpass (user secaudit_ro)
2026-12-08 18:00:04 [INFO] connected: PostgreSQL 16.16 (read-only transaction, statement_timeout=30s)
2026-12-08 18:00:04 [INFO] mode: --db orders
2026-12-08 18:00:04 [INFO] database orders: 8 schemas, 20 tables (with views and sequences), 3 functions, 2 types, 4 default-privilege entries, 5 foreign-data objects
2026-12-08 18:00:04 [INFO] databases: 1 checked (orders); not checked: none
2026-12-08 18:00:04 [INFO] role filters: include *; exclude rds*,pg_*; full access roles: rds_superuser; owners_once=yes
2026-12-08 18:00:04 [INFO] schema filters: include *; exclude pg_catalog,information_schema,pg_toast; collapse_same_schema=yes
2026-12-08 18:00:05 [INFO] roles: 557 (486 logins, 71 group roles); PUBLIC grants always included
2026-12-08 18:00:05 [INFO] members of carol: 0 (0 logins, 0 group roles; 0 direct, 0 only through other roles); 0 risky, 0 with stale flags; belongs to 3 roles (1 direct, 2 only through other roles); 0 risky
2026-12-08 18:00:05 [INFO] 'NOLOGIN group, no grants found' looks only at the database of this run (--db); use --all-dbs to look at every database
2026-12-08 18:00:05 [INFO] connected now: unknown, because secaudit_ro cannot see other sessions (it needs pg_read_all_stats or superuser)
Output (3 files):
  /home/dba/pg-perms-inventory/out/pg_perms_127-0-0-1-55540_members-of-carol_20261208_180004.csv
  /home/dba/pg-perms-inventory/out/pg_perms_127-0-0-1-55540_members-of-carol_20261208_180004.html
  /home/dba/pg-perms-inventory/out/pg_perms_127-0-0-1-55540_members-of-carol_20261208_180004.txt
$ sed -n '/^Totals/,$p' out/pg_perms_127-0-0-1-55540_members-of-carol_*.txt
Totals:      0 members of carol (0 logins, 0 groups; 0 direct, 0 only through other roles); 0 risky; 0 with stale flags; belongs to 3 roles (1 direct, 2 only through other roles; 0 risky); 1 of 1 databases checked

Role:        carol (login)

Roles carol belongs to
  ROLE               HOW IT GOT IN              INHERITS WITHOUT SET ROLE  SET ROLE  ADMIN OPTION  RISKY, GAINED THROUGH IT
  app_admin (group)  direct                     yes                        yes       no            -
  app_write (group)  via app_admin              yes                        yes       no            -
  app_read (group)   via app_admin → app_write  yes                        yes       no            -

Members of carol
  (no members)
```

The CSV: every row reads "member is a member of role"; `direction` says which list the row is in, `set_role` is the SET ROLE column (both at the end).

```
"server","port","role","member","member_type","can_login","how_it_got_in","membership_chain","inherits_without_set_role","admin_option","connected_now","risky_flags","stale_flags","collected_at","direction","set_role"
"=""127.0.0.1""","=""55540""","app_admin","carol","login","yes","direct","carol → app_admin","yes","no","","","","=""2026-12-08 18:00:04 IST""","belongs_to","yes"
"=""127.0.0.1""","=""55540""","app_write","carol","login","yes","via app_admin","carol → app_admin → app_write","yes","no","","","","=""2026-12-08 18:00:04 IST""","belongs_to","yes"
"=""127.0.0.1""","=""55540""","app_read","carol","login","yes","via app_admin → app_write","carol → app_admin → app_write → app_read","yes","no","","","","=""2026-12-08 18:00:04 IST""","belongs_to","yes"
```

A role in the middle shows both lists:

```
$ ./pg_perms_inventory.sh --server 127.0.0.1:55540 --db orders --members-of app_write -o out
$ sed -n '/^Role:/,$p' out/pg_perms_127-0-0-1-55540_members-of-app_write_*.txt
Role:        app_write (group)

Roles app_write belongs to
  ROLE              HOW IT GOT IN  INHERITS WITHOUT SET ROLE  SET ROLE  ADMIN OPTION  RISKY, GAINED THROUGH IT
  app_read (group)  direct         yes                        yes       no            -

Members of app_write
  MEMBER             HOW IT GOT IN  CAN LOG IN  INHERITS WITHOUT SET ROLE  ADMIN OPTION  CONNECTED NOW  RISKY  STALE
  app_admin (group)  direct         no          yes                        no            -              -      [STALE: NOLOGIN group, 1 member, no grants found]
  bob (login)        direct         yes         yes                        no            unknown        -      -
  hr_team (group)    direct         no          yes                        no            -              -      [STALE: NOLOGIN group, 1 member, no grants found]
  carol (login)      via app_admin  yes         yes                        no            unknown        -      -
  grace (login)      via hr_team    yes         yes                        no            unknown        -      -
```

Risky, gained through a role: `dba_manideep` gets full access through `rds_superuser` (a `full_access_roles` role). `SUPERUSER (by SET ROLE x)` and `CREATEROLE (by SET ROLE x)` appear the same way when a route allows SET ROLE all the way to a superuser or a CREATEROLE role (attributes are never inherited).

```
$ ./pg_perms_inventory.sh --server 127.0.0.1:55540 --db orders --members-of dba_manideep -o out
$ sed -n '/^Roles dba_manideep/,/^$/p' out/pg_perms_127-0-0-1-55540_members-of-dba_manideep_*.txt
Roles dba_manideep belongs to
  ROLE                   HOW IT GOT IN  INHERITS WITHOUT SET ROLE  SET ROLE  ADMIN OPTION  RISKY, GAINED THROUGH IT
  app_rw (group)         direct         yes                        yes       yes           -
  rds_superuser (group)  direct         yes                        yes       no            [RISK: rds_superuser (full access)]
  app_owner (group)      via app_rw     yes                        yes       yes           -
```
