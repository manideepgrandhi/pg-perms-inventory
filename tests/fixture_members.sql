-- tests/fixture_members.sql - nested roles for the members views (--members-of, the clickable role names).
-- Loaded by tests/run_tests.sh AFTER the main tests, as the postgres superuser, on both throw-away servers.
-- The role to look at is mt_target. Every role below says what the report must show for it.
SELECT current_setting('server_version_num')::int >= 160000 AS v16 \gset

CREATE ROLE mt_target NOLOGIN;                                    -- the role asked for; it holds a grant (below)
CREATE ROLE mt_direct LOGIN CONNECTION LIMIT 0;                   -- direct member; stale: connection limit 0
GRANT mt_target TO mt_direct;
CREATE ROLE mt_expired LOGIN VALID UNTIL '2020-01-01 12:00:00+00';            -- direct member; stale: password expired 2020-01-01
GRANT mt_target TO mt_expired;
CREATE ROLE mt_group_ng NOLOGIN;                                  -- group with 1 member and no grants: stale
GRANT mt_target TO mt_group_ng;
CREATE ROLE mt_deep LOGIN;                                        -- member through mt_group_ng
GRANT mt_group_ng TO mt_deep;
CREATE ROLE mt_group_g NOLOGIN;                                   -- group with a grant: no stale flag
GRANT mt_target TO mt_group_g;
CREATE ROLE mt_viag LOGIN;                                        -- member through mt_group_g
GRANT mt_group_g TO mt_viag;
CREATE ROLE mt_both LOGIN;                                        -- direct AND through mt_group_g: routes joined on one row
GRANT mt_target TO mt_both;
GRANT mt_group_g TO mt_both;
CREATE ROLE mt_super LOGIN SUPERUSER;                             -- risky: SUPERUSER; admin: superuser can grant any role
GRANT mt_target TO mt_super;
CREATE ROLE mt_adm NOLOGIN;                                       -- holds rds_superuser (a full_access_roles role)
GRANT rds_superuser TO mt_adm;
GRANT mt_target TO mt_adm;
CREATE ROLE mt_via_adm LOGIN;                                     -- risky: rds_superuser member via mt_adm
GRANT mt_adm TO mt_via_adm;
CREATE ROLE mt_cr LOGIN CREATEROLE;                               -- risky: CREATEROLE
GRANT mt_target TO mt_cr;
CREATE ROLE mt_crgrp NOLOGIN CREATEROLE;
GRANT mt_target TO mt_crgrp;
CREATE ROLE mt_cr_via LOGIN;                                      -- risky: member of mt_crgrp (CREATEROLE)
GRANT mt_crgrp TO mt_cr_via;
CREATE ROLE mt_admin LOGIN;                                       -- admin option on mt_target
GRANT mt_target TO mt_admin WITH ADMIN OPTION;
CREATE ROLE mt_conn LOGIN;                                        -- has a session while the tests run (connected now = yes)
GRANT mt_target TO mt_conn;
CREATE ROLE "=mt_formula" LOGIN;                                  -- a name Excel would read as a formula
GRANT mt_target TO "=mt_formula";
CREATE ROLE "mt_<i>x" LOGIN;                                      -- a name that must be escaped in HTML
GRANT mt_target TO "mt_<i>x";
CREATE ROLE rds_mt_member LOGIN;                                  -- hidden by role_exclude (rds*): never listed as a member
GRANT mt_target TO rds_mt_member;

CREATE ROLE mt_noinh LOGIN NOINHERIT;                             -- member that does not inherit (PostgreSQL 16 and later: WITH INHERIT FALSE)
\if :v16
GRANT mt_target TO mt_noinh WITH INHERIT FALSE;
CREATE ROLE mt_noset LOGIN;                                       -- PostgreSQL 16 and later only: a grant without SET ROLE
GRANT mt_target TO mt_noset WITH SET FALSE;
CREATE ROLE mt_nosetcr LOGIN;                                     -- member of mt_crgrp without SET: CREATEROLE is not usable
GRANT mt_crgrp TO mt_nosetcr WITH SET FALSE;
\else
GRANT mt_target TO mt_noinh;
\endif

\c orders
CREATE SCHEMA mt_s;
GRANT USAGE ON SCHEMA mt_s TO mt_target, mt_group_g;
