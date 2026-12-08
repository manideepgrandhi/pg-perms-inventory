-- lib/facts.sql - server-level and database-level facts for pg_perms_inventory.sh, as ONE line of JSON.
-- Run by the script with:  psql -X -q -At -w -v ON_ERROR_STOP=1 -v stmt_timeout=VALUE -f lib/facts.sql
-- The whole file is a single READ ONLY transaction that only reads system catalogs. It changes nothing.
-- Works on PostgreSQL 14 and later (memberships use the grant options of 16 and later when present;
-- parameter privileges need 15 and later).
BEGIN READ ONLY;

SELECT set_config('statement_timeout', :'stmt_timeout', true) AS _t \gset

SELECT current_setting('server_version_num')::int >= 160000 AS v16,
       current_setting('server_version_num')::int >= 150000 AS v15 \gset

-- roles (one row each, login or not)
SELECT coalesce(json_agg(json_build_object(
           'oid', r.oid::bigint, 'name', r.rolname, 'login', r.rolcanlogin, 'super', r.rolsuper,
           'createrole', r.rolcreaterole, 'createdb', r.rolcreatedb, 'replication', r.rolreplication,
           'bypassrls', r.rolbypassrls, 'inherit', r.rolinherit, 'connlimit', r.rolconnlimit,
           'valid_until', CASE WHEN r.rolvaliduntil IS NULL THEN NULL
                               WHEN isfinite(r.rolvaliduntil) THEN to_char(r.rolvaliduntil AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI:SS "UTC"')
                               ELSE r.rolvaliduntil::text END,
           'expired', (r.rolvaliduntil IS NOT NULL AND r.rolvaliduntil < now()),
           'predefined', r.oid < 16384) ORDER BY r.rolname), '[]') AS roles
FROM pg_roles r \gset

-- memberships: PostgreSQL 16 keeps admin / inherit / set per grant; before that inherit is the member's own INHERIT attribute
\if :v16
SELECT coalesce(json_agg(json_build_object(
           'member', m.rolname, 'grp', g.rolname, 'grantor', gr.rolname,
           'admin', am.admin_option, 'inherit', am.inherit_option, 'set', am.set_option, 'per_grant', true)
           ORDER BY m.rolname, g.rolname), '[]') AS memberships
FROM pg_auth_members am
JOIN pg_roles m ON m.oid = am.member
JOIN pg_roles g ON g.oid = am.roleid
LEFT JOIN pg_roles gr ON gr.oid = am.grantor \gset
\else
SELECT coalesce(json_agg(json_build_object(
           'member', m.rolname, 'grp', g.rolname, 'grantor', gr.rolname,
           'admin', am.admin_option, 'inherit', m.rolinherit, 'set', true, 'per_grant', false)
           ORDER BY m.rolname, g.rolname), '[]') AS memberships
FROM pg_auth_members am
JOIN pg_roles m ON m.oid = am.member
JOIN pg_roles g ON g.oid = am.roleid
LEFT JOIN pg_roles gr ON gr.oid = am.grantor \gset
\endif

-- per-role settings (pg_db_role_setting), global or limited to one database
SELECT coalesce(json_agg(json_build_object(
           'role', r.rolname, 'database', d.datname, 'settings', s.setconfig)
           ORDER BY r.rolname, d.datname NULLS FIRST), '[]') AS role_settings
FROM pg_db_role_setting s
JOIN pg_roles r ON r.oid = s.setrole
LEFT JOIN pg_database d ON d.oid = s.setdatabase
WHERE s.setrole <> 0 \gset

-- tablespaces with their privileges (a missing ACL means the default ACL)
SELECT coalesce(json_agg(json_build_object(
           'oid', t.oid::bigint, 'name', t.spcname, 'owner', o.rolname,
           'acl', (SELECT coalesce(json_agg(json_build_object(
                       'grantor', gr.rolname, 'grantee', CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE ge.rolname END,
                       'priv', a.privilege_type, 'grantable', a.is_grantable)), '[]')
                   FROM aclexplode(coalesce(t.spcacl, acldefault('t', t.spcowner))) a
                   LEFT JOIN pg_roles ge ON ge.oid = a.grantee
                   LEFT JOIN pg_roles gr ON gr.oid = a.grantor))
           ORDER BY t.spcname), '[]') AS tablespaces
FROM pg_tablespace t
JOIN pg_roles o ON o.oid = t.spcowner \gset

-- parameter privileges (pg_parameter_acl): PostgreSQL 15 and later
\if :v15
SELECT coalesce(json_agg(json_build_object(
           'name', p.parname,
           'acl', (SELECT coalesce(json_agg(json_build_object(
                       'grantor', gr.rolname, 'grantee', CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE ge.rolname END,
                       'priv', a.privilege_type, 'grantable', a.is_grantable)), '[]')
                   FROM aclexplode(p.paracl) a
                   LEFT JOIN pg_roles ge ON ge.oid = a.grantee
                   LEFT JOIN pg_roles gr ON gr.oid = a.grantor))
           ORDER BY p.parname), '[]') AS parameters
FROM pg_parameter_acl p \gset
\else
SELECT '[]' AS parameters \gset
\endif

-- databases with owner and privileges (a missing ACL means the default ACL); readable without connecting to them
SELECT coalesce(json_agg(json_build_object(
           'name', d.datname, 'owner', o.rolname, 'allowconn', d.datallowconn, 'template', d.datistemplate,
           'acl', (SELECT coalesce(json_agg(json_build_object(
                       'grantor', gr.rolname, 'grantee', CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE ge.rolname END,
                       'priv', a.privilege_type, 'grantable', a.is_grantable)), '[]')
                   FROM aclexplode(coalesce(d.datacl, acldefault('d', d.datdba))) a
                   LEFT JOIN pg_roles ge ON ge.oid = a.grantee
                   LEFT JOIN pg_roles gr ON gr.oid = a.grantor))
           ORDER BY d.datname), '[]') AS databases
FROM pg_database d
JOIN pg_roles o ON o.oid = d.datdba \gset

-- client sessions right now, per login (for "connected now" in the members views; this run's own session is not counted). A login without pg_read_all_stats (or superuser)
-- can see only its own sessions in pg_stat_activity, so the answer says whether the others are visible. Postgres keeps no last-login time.
SELECT pg_has_role(current_user, 'pg_read_all_stats', 'USAGE') AS sessions_visible \gset
SELECT coalesce(json_agg(json_build_object('user', a.usename, 'count', a.n) ORDER BY a.usename), '[]') AS sessions
FROM (SELECT usename, count(*) AS n FROM pg_stat_activity WHERE backend_type = 'client backend' AND usename IS NOT NULL AND pid <> pg_backend_pid() GROUP BY usename) a \gset

SELECT json_build_object(
    'version', version(),
    'version_num', current_setting('server_version_num')::int,
    'login', current_user,
    'read_only', current_setting('transaction_read_only'),
    'statement_timeout', current_setting('statement_timeout'),
    'in_recovery', pg_is_in_recovery(),
    'has_read_all_settings', pg_has_role(current_user, 'pg_read_all_settings', 'member'),
    'sessions_visible', :'sessions_visible'::boolean,
    'sessions', :'sessions'::json,
    'roles', :'roles'::json,
    'memberships', :'memberships'::json,
    'role_settings', :'role_settings'::json,
    'tablespaces', :'tablespaces'::json,
    'parameters', :'parameters'::json,
    'databases', :'databases'::json);

COMMIT;
