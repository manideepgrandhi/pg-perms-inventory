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
