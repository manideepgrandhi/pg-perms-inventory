-- tests/fixture.sql - the throw-away server used by run_tests.sh: roles, databases and privileges that mimic an Aurora /
-- RDS server (rdsadmin, rds_superuser) with the mock layout of the design review: databases orders, billing, reporting
-- (the audit login has no CONNECT there) and parked (connections switched off).
-- psql variables: tag (a|b), audit_pw, tsdir (an empty folder owned by the server's user).
\set ON_ERROR_STOP on
SELECT current_setting('server_version_num')::int >= 150000 AS v15,
       current_setting('server_version_num')::int >= 160000 AS v16 \gset

-- simulated RDS roles
CREATE ROLE rdsadmin LOGIN SUPERUSER;
CREATE ROLE rds_superuser NOLOGIN;
CREATE ROLE rds_decoy NOLOGIN;

-- the audit login: member of pg_read_all_settings (the tests also run as app_user, a plain login, to show it is not required)
CREATE ROLE secaudit_ro LOGIN PASSWORD :'audit_pw';
GRANT pg_read_all_settings TO secaudit_ro;

-- application roles
CREATE ROLE app_owner NOLOGIN;
CREATE ROLE app_rw NOLOGIN;
CREATE ROLE app_ro NOLOGIN;
GRANT app_owner TO app_rw;
CREATE ROLE app_user LOGIN PASSWORD 'x';
GRANT app_rw TO app_user;
CREATE ROLE report_user LOGIN NOINHERIT CONNECTION LIMIT 10 PASSWORD 'x';
GRANT app_ro TO report_user;
CREATE ROLE etl_svc LOGIN CONNECTION LIMIT 5 PASSWORD 'x';
CREATE ROLE dba_manideep LOGIN CREATEROLE CREATEDB VALID UNTIL '2026-12-31' PASSWORD 'x';
GRANT rds_superuser TO dba_manideep;
GRANT app_rw TO dba_manideep WITH ADMIN OPTION;
CREATE ROLE billing_owner NOLOGIN;
CREATE ROLE billing_rw NOLOGIN;
CREATE ROLE billing_ro NOLOGIN;
GRANT billing_owner TO billing_rw;
CREATE ROLE billing_app LOGIN PASSWORD 'x';
GRANT billing_rw TO billing_app;
CREATE ROLE report_owner NOLOGIN;
-- effective access: a three-hop chain whose last hop is not inherited (chain_b is NOINHERIT, so it does not inherit chain_c;
-- chain_a inherits chain_b), and the predefined data roles, reached directly (etl_svc) and through a group (app_ro)
CREATE ROLE chain_c NOLOGIN;
CREATE ROLE chain_b NOLOGIN NOINHERIT;
CREATE ROLE chain_a LOGIN PASSWORD 'x';
GRANT chain_c TO chain_b;
GRANT chain_b TO chain_a;
GRANT pg_read_all_data TO app_ro;
GRANT pg_write_all_data TO etl_svc;
-- PostgreSQL 16 keeps INHERIT / SET per grant: etl_svc holds app_ro without INHERIT but may SET ROLE
\if :v16
GRANT app_ro TO etl_svc WITH INHERIT FALSE, SET TRUE;
\else
GRANT app_ro TO etl_svc;
\endif

-- names that must not break the CSV, the HTML or a pattern
CREATE ROLE "<script>alert(1)</script>" LOGIN;
CREATE ROLE "=HYPERLINK(""http://x"",""y"")" LOGIN;
CREATE ROLE "-lead" LOGIN;
CREATE ROLE "0123" LOGIN;
\set tag_role role_only_on_:tag
CREATE ROLE :"tag_role" NOLOGIN;

-- databases
CREATE DATABASE orders OWNER app_owner;
CREATE DATABASE billing OWNER billing_owner;
CREATE DATABASE reporting OWNER report_owner;
CREATE DATABASE parked OWNER postgres ALLOW_CONNECTIONS false;

-- orders: the default (PUBLIC may connect); app_rw may also create schemas and pass that on
GRANT CREATE ON DATABASE orders TO app_rw WITH GRANT OPTION;
-- billing: no PUBLIC; direct grants, a group grant (app_rw, reached through memberships) and a NOINHERIT path (app_ro)
REVOKE ALL ON DATABASE billing FROM PUBLIC;
GRANT CONNECT ON DATABASE billing TO billing_app, etl_svc, secaudit_ro;
GRANT CONNECT, TEMP ON DATABASE billing TO app_rw;
GRANT CONNECT ON DATABASE billing TO app_ro;
-- reporting: not even the audit login may connect
REVOKE ALL ON DATABASE reporting FROM PUBLIC;
GRANT CONNECT ON DATABASE reporting TO report_user, report_owner;

-- per-role settings, one of them limited to a database; two look like secrets
ALTER ROLE etl_svc SET work_mem = '128MB';
ALTER ROLE etl_svc SET app.api_token = 's3cr3t-token-VALUE';
ALTER ROLE etl_svc SET app.db_password = 'hunter2-VALUE';
ALTER ROLE dba_manideep SET statement_timeout = 0;
ALTER ROLE app_user IN DATABASE orders SET search_path = 'orders_schema';

-- tablespace privileges (the folder must exist and be empty)
CREATE TABLESPACE orders_data OWNER app_owner LOCATION :'tsdir';
GRANT CREATE ON TABLESPACE orders_data TO app_rw;

-- parameter privileges: PostgreSQL 15 and later
\if :v15
GRANT SET ON PARAMETER work_mem TO dba_manideep;
GRANT ALTER SYSTEM ON PARAMETER log_min_duration_statement TO etl_svc;
\endif

-- ============================================================================ objects, defaults, row security, foreign data
-- a login that is a superuser, to show the user-mapping options a superuser may read (the tests mask them anyway)
CREATE ROLE secaudit_super LOGIN SUPERUSER PASSWORD :'audit_pw';
SELECT EXISTS (SELECT 1 FROM pg_available_extensions WHERE name = 'postgres_fdw') AS has_pgfdw \gset

-- ------------------------------------------------------------------ database orders
\connect orders
CREATE SCHEMA reporting AUTHORIZATION app_owner;
CREATE SCHEMA warehouse AUTHORIZATION app_owner;
CREATE SCHEMA scratch_tmp AUTHORIZATION app_owner;          -- the tests leave it out with schema_exclude
CREATE SCHEMA "=odd" AUTHORIZATION app_owner;               -- hostile schema and table names
GRANT USAGE ON SCHEMA reporting TO app_ro;
GRANT USAGE, CREATE ON SCHEMA reporting TO app_rw;
GRANT USAGE ON SCHEMA warehouse TO etl_svc;
GRANT USAGE ON SCHEMA "=odd" TO app_ro;

-- three tables with the same owner; app_rw and app_ro hold the same privileges on all three (one collapsed row each)
CREATE TABLE public.customers (id serial PRIMARY KEY, name text, ssn text, tenant_id integer);
CREATE TABLE public.orders (id serial PRIMARY KEY, customer_id integer);
CREATE TABLE public.order_items (id serial PRIMARY KEY, order_id integer);
ALTER TABLE public.customers OWNER TO app_owner;
ALTER TABLE public.orders OWNER TO app_owner;
ALTER TABLE public.order_items OWNER TO app_owner;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.customers, public.orders, public.order_items TO app_rw;
GRANT SELECT ON public.orders TO chain_c;                     -- reached by chain_a only through a hop that does not inherit
GRANT SELECT ON public.customers, public.orders, public.order_items TO app_ro;
GRANT SELECT, INSERT, UPDATE ON public.customers, public.orders, public.order_items TO etl_svc;
GRANT DELETE ON public.orders TO etl_svc;                   -- etl_svc differs on one table: listed table by table
GRANT SELECT ON public.orders TO app_user;                  -- a direct grant for a login role
GRANT USAGE, SELECT, UPDATE ON ALL SEQUENCES IN SCHEMA public TO app_rw;
GRANT SELECT ON public.customers_id_seq TO app_ro;
-- column-level grants
GRANT SELECT (ssn) ON public.customers TO dba_manideep;
GRANT UPDATE (name) ON public.customers TO etl_svc;

CREATE VIEW reporting.daily_sales AS SELECT customer_id, count(*) AS n FROM public.orders GROUP BY customer_id;
CREATE MATERIALIZED VIEW reporting.monthly_sales AS SELECT customer_id, count(*) AS n FROM public.orders GROUP BY customer_id;
ALTER VIEW reporting.daily_sales OWNER TO app_owner;
ALTER MATERIALIZED VIEW reporting.monthly_sales OWNER TO app_owner;
GRANT SELECT ON reporting.daily_sales, reporting.monthly_sales TO app_ro;

CREATE TABLE "=odd"."<i>t</i>" (id integer);
ALTER TABLE "=odd"."<i>t</i>" OWNER TO app_owner;
GRANT SELECT ON "=odd"."<i>t</i>" TO app_ro;
CREATE TABLE scratch_tmp.junk (id integer);
ALTER TABLE scratch_tmp.junk OWNER TO app_owner;
GRANT SELECT ON scratch_tmp.junk TO app_ro;

-- functions: app_rw may execute both (collapsed); get_order is closed to PUBLIC, get_customer keeps the default
CREATE FUNCTION public.get_customer(integer) RETURNS text LANGUAGE sql AS $$ SELECT 'x'::text $$;
CREATE FUNCTION public.get_order(integer) RETURNS text LANGUAGE sql AS $$ SELECT 'y'::text $$;
CREATE PROCEDURE public.refresh_reporting() LANGUAGE sql AS $$ SELECT 1 $$;
ALTER FUNCTION public.get_customer(integer) OWNER TO app_owner;
ALTER FUNCTION public.get_order(integer) OWNER TO app_owner;
ALTER PROCEDURE public.refresh_reporting() OWNER TO app_owner;
REVOKE EXECUTE ON FUNCTION public.get_order(integer) FROM PUBLIC;
REVOKE EXECUTE ON PROCEDURE public.refresh_reporting() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_customer(integer), public.get_order(integer) TO app_rw;
GRANT EXECUTE ON PROCEDURE public.refresh_reporting() TO etl_svc;

-- types and domains (PUBLIC has USAGE by default: both rows collapse)
CREATE TYPE public.order_status AS ENUM ('new', 'paid');
CREATE DOMAIN public.zip AS text;
ALTER TYPE public.order_status OWNER TO app_owner;
ALTER DOMAIN public.zip OWNER TO app_owner;

-- row-level security
ALTER TABLE public.customers ENABLE ROW LEVEL SECURITY;
CREATE POLICY customers_by_tenant ON public.customers TO app_rw USING (tenant_id = current_setting('app.tenant_id', true)::integer);
ALTER TABLE public.orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.orders FORCE ROW LEVEL SECURITY;
CREATE POLICY orders_read_all ON public.orders FOR SELECT USING (true);
CREATE POLICY orders_no_zero ON public.orders AS RESTRICTIVE FOR UPDATE TO app_rw USING (id > 0);

-- default privileges: per creating role and schema, and one global that closes the PUBLIC default of new functions
ALTER DEFAULT PRIVILEGES FOR ROLE app_owner IN SCHEMA public GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO app_rw;
ALTER DEFAULT PRIVILEGES FOR ROLE app_owner IN SCHEMA public GRANT USAGE, SELECT, UPDATE ON SEQUENCES TO app_rw;
ALTER DEFAULT PRIVILEGES FOR ROLE app_owner IN SCHEMA reporting GRANT SELECT ON TABLES TO app_ro;
ALTER DEFAULT PRIVILEGES FOR ROLE app_owner REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;

-- foreign data: a wrapper from postgres_fdw (or a plain one when the extension is not installed), a server, user mappings
\if :has_pgfdw
CREATE EXTENSION postgres_fdw;
\else
CREATE FOREIGN DATA WRAPPER postgres_fdw;
\endif
GRANT USAGE ON FOREIGN DATA WRAPPER postgres_fdw TO app_owner WITH GRANT OPTION;
CREATE SERVER billing_prd FOREIGN DATA WRAPPER postgres_fdw OPTIONS (host 'billing.internal', port '5432', dbname 'billing');
ALTER SERVER billing_prd OWNER TO app_owner;
GRANT USAGE ON FOREIGN SERVER billing_prd TO app_rw WITH GRANT OPTION;
GRANT USAGE ON FOREIGN SERVER billing_prd TO secaudit_ro;
-- the mapping of etl_svc: the audit login is neither owner nor that role, so it cannot read the options
CREATE USER MAPPING FOR etl_svc SERVER billing_prd OPTIONS (user 'billing_etl', password 'fdw-pw-VALUE');
-- the audit login's own mapping: it may read this one
CREATE USER MAPPING FOR secaudit_ro SERVER billing_prd OPTIONS (user 'self_remote', password 'self-pw-VALUE');
-- a plain wrapper that accepts any option, to test masking of secret-looking option names
CREATE FOREIGN DATA WRAPPER legacy_fdw OPTIONS (endpoint 'legacy.internal', api_key 'wrapper-key-VALUE');
CREATE SERVER legacy_srv TYPE 'rest' VERSION '2' FOREIGN DATA WRAPPER legacy_fdw OPTIONS (host 'legacy.internal', sslkey '/secret/sslkey-VALUE');
CREATE USER MAPPING FOR PUBLIC SERVER legacy_srv OPTIONS (user 'ro_remote', password 'public-map-pw-VALUE');
CREATE FOREIGN TABLE warehouse.billing_customers (id integer, name text) SERVER billing_prd OPTIONS (schema_name 'billing', table_name 'customers');
ALTER FOREIGN TABLE warehouse.billing_customers OWNER TO app_owner;
GRANT SELECT ON warehouse.billing_customers TO etl_svc;

-- ------------------------------------------------------------------ database billing
\connect billing
CREATE SCHEMA invoices AUTHORIZATION billing_owner;
GRANT USAGE ON SCHEMA invoices TO billing_rw, billing_ro;
CREATE TABLE invoices.invoice (id integer);
CREATE TABLE invoices.invoice_line (id integer);
ALTER TABLE invoices.invoice OWNER TO billing_owner;
ALTER TABLE invoices.invoice_line OWNER TO billing_owner;
GRANT SELECT, INSERT ON invoices.invoice, invoices.invoice_line TO billing_rw;
GRANT SELECT ON invoices.invoice TO billing_ro;
