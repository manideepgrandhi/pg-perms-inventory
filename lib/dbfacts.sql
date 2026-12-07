-- lib/dbfacts.sql - schema, object, default-privilege and foreign-data facts of ONE database, as ONE line of JSON.
-- Run by the script (connected to that database) with:
--   psql -X -q -At -w -v ON_ERROR_STOP=1 -v stmt_timeout=VALUE -v schema_inc=JSON_ARRAY -v schema_exc=JSON_ARRAY -f lib/dbfacts.sql
-- schema_inc / schema_exc are JSON arrays of regular expressions made from schema_include / schema_exclude.
-- One READ ONLY transaction, system catalogs only. Objects that belong to an extension are left out (except foreign data
-- wrappers, which are the point of the foreign-data level). Works on PostgreSQL 14 and later.
BEGIN READ ONLY;

SELECT set_config('statement_timeout', :'stmt_timeout', true) AS _t \gset

SELECT ARRAY(SELECT json_array_elements_text(:'schema_inc'::json)) AS inc_re,
       ARRAY(SELECT json_array_elements_text(:'schema_exc'::json)) AS exc_re \gset

-- acl_pre ACLEXPR acl_post  =  the privileges of one ACL as a JSON list (grantor, grantee, privilege, grantable)
\set acl_pre 'SELECT coalesce(json_agg(json_build_object(''grantor'', gr.rolname, ''grantee'', CASE WHEN a.grantee = 0 THEN ''PUBLIC'' ELSE ge.rolname END, ''priv'', a.privilege_type, ''grantable'', a.is_grantable)), ''[]'') FROM aclexplode('
\set acl_post ') a LEFT JOIN pg_roles ge ON ge.oid = a.grantee LEFT JOIN pg_roles gr ON gr.oid = a.grantor'

-- schemas
SELECT coalesce(json_agg(json_build_object(
           'name', n.nspname, 'owner', o.rolname,
           'acl', (:acl_pre coalesce(n.nspacl, acldefault('n', n.nspowner)) :acl_post)) ORDER BY n.nspname), '[]') AS schemas
FROM pg_namespace n JOIN pg_roles o ON o.oid = n.nspowner
WHERE n.nspname ~ ANY(:'inc_re'::text[]) AND n.nspname !~ ALL(:'exc_re'::text[])
  AND n.oid <> pg_my_temp_schema() AND NOT pg_is_other_temp_schema(n.oid) \gset

-- user schemas the filters leave out (the report says how many were hidden; the system schemas are always out and not counted)
SELECT coalesce(json_agg(n.nspname ORDER BY n.nspname), '[]') AS hidden_schemas
FROM pg_namespace n
WHERE NOT (n.nspname ~ ANY(:'inc_re'::text[]) AND n.nspname !~ ALL(:'exc_re'::text[]))
  AND n.nspname NOT IN ('pg_catalog', 'information_schema', 'pg_toast')
  AND n.oid <> pg_my_temp_schema() AND NOT pg_is_other_temp_schema(n.oid) \gset

-- tables, views, materialized views and sequences (foreign tables come with the foreign-data facts)
SELECT coalesce(json_agg(json_build_object(
           'schema', n.nspname, 'name', c.relname, 'owner', o.rolname,
           'kind', CASE c.relkind WHEN 'v' THEN 'view' WHEN 'm' THEN 'matview' WHEN 'S' THEN 'sequence' ELSE 'table' END,
           'acl', (:acl_pre coalesce(c.relacl, acldefault((CASE WHEN c.relkind = 'S' THEN 's' ELSE 'r' END)::"char", c.relowner)) :acl_post))
           ORDER BY n.nspname, c.relname), '[]') AS relations
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
JOIN pg_roles o ON o.oid = c.relowner
WHERE c.relkind IN ('r', 'p', 'v', 'm', 'S')
  AND n.nspname ~ ANY(:'inc_re'::text[]) AND n.nspname !~ ALL(:'exc_re'::text[])
  AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.classid = 'pg_class'::regclass AND d.objid = c.oid AND d.deptype = 'e') \gset

-- column-level privileges (only columns that have their own ACL)
SELECT coalesce(json_agg(json_build_object(
           'schema', n.nspname, 'table', c.relname, 'column', a.attname, 'owner', o.rolname,
           'acl', (:acl_pre a.attacl :acl_post)) ORDER BY n.nspname, c.relname, a.attnum), '[]') AS col_privs
FROM pg_attribute a
JOIN pg_class c ON c.oid = a.attrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
JOIN pg_roles o ON o.oid = c.relowner
WHERE a.attacl IS NOT NULL AND a.attnum > 0 AND NOT a.attisdropped
  AND c.relkind IN ('r', 'p', 'v', 'm', 'f')
  AND n.nspname ~ ANY(:'inc_re'::text[]) AND n.nspname !~ ALL(:'exc_re'::text[])
  AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.classid = 'pg_class'::regclass AND d.objid = c.oid AND d.deptype = 'e') \gset

-- functions, procedures, aggregates
SELECT coalesce(json_agg(json_build_object(
           'schema', n.nspname, 'name', p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')', 'owner', o.rolname,
           'kind', CASE WHEN p.prokind = 'p' THEN 'procedure' ELSE 'function' END,
           'acl', (:acl_pre coalesce(p.proacl, acldefault('f', p.proowner)) :acl_post))
           ORDER BY n.nspname, p.proname, p.oid), '[]') AS functions
FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
JOIN pg_roles o ON o.oid = p.proowner
WHERE n.nspname ~ ANY(:'inc_re'::text[]) AND n.nspname !~ ALL(:'exc_re'::text[])
  AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.classid = 'pg_proc'::regclass AND d.objid = p.oid AND d.deptype = 'e') \gset

-- types and domains (not array types, not the row type of a table)
SELECT coalesce(json_agg(json_build_object(
           'schema', n.nspname, 'name', t.typname, 'owner', o.rolname,
           'kind', 'type',
           'acl', (:acl_pre coalesce(t.typacl, acldefault('T', t.typowner)) :acl_post))
           ORDER BY n.nspname, t.typname), '[]') AS types
FROM pg_type t
JOIN pg_namespace n ON n.oid = t.typnamespace
JOIN pg_roles o ON o.oid = t.typowner
WHERE n.nspname ~ ANY(:'inc_re'::text[]) AND n.nspname !~ ALL(:'exc_re'::text[])
  AND NOT EXISTS (SELECT 1 FROM pg_type e WHERE e.typarray = t.oid)
  AND (t.typrelid = 0 OR EXISTS (SELECT 1 FROM pg_class rc WHERE rc.oid = t.typrelid AND rc.relkind = 'c'))
  AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.classid = 'pg_type'::regclass AND d.objid = t.oid AND d.deptype = 'e') \gset

-- procedural languages (not tied to a schema)
SELECT coalesce(json_agg(json_build_object(
           'schema', '', 'name', l.lanname, 'owner', o.rolname, 'kind', 'language',
           'acl', (:acl_pre coalesce(l.lanacl, acldefault('l', l.lanowner)) :acl_post)) ORDER BY l.lanname), '[]') AS languages
FROM pg_language l
JOIN pg_roles o ON o.oid = l.lanowner
WHERE NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.classid = 'pg_language'::regclass AND d.objid = l.oid AND d.deptype = 'e') \gset

-- row-level security policies, with the table's RLS switches
SELECT coalesce(json_agg(json_build_object(
           'schema', n.nspname, 'table', c.relname, 'policy', pol.polname,
           'cmd', CASE pol.polcmd WHEN 'r' THEN 'SELECT' WHEN 'a' THEN 'INSERT' WHEN 'w' THEN 'UPDATE' WHEN 'd' THEN 'DELETE' ELSE 'ALL' END,
           'permissive', pol.polpermissive,
           'roles', (SELECT coalesce(json_agg(CASE WHEN x = 0 THEN 'PUBLIC' ELSE (SELECT r.rolname FROM pg_roles r WHERE r.oid = x) END), '[]') FROM unnest(pol.polroles) x),
           'using', pg_get_expr(pol.polqual, pol.polrelid), 'check', pg_get_expr(pol.polwithcheck, pol.polrelid),
           'enabled', c.relrowsecurity, 'forced', c.relforcerowsecurity)
           ORDER BY n.nspname, c.relname, pol.polname), '[]') AS policies
FROM pg_policy pol
JOIN pg_class c ON c.oid = pol.polrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname ~ ANY(:'inc_re'::text[]) AND n.nspname !~ ALL(:'exc_re'::text[]) \gset

-- default privileges (ALTER DEFAULT PRIVILEGES): per creating role, schema (null = global) and object type
SELECT coalesce(json_agg(json_build_object(
           'creator', r.rolname, 'schema', n.nspname,
           'kind', CASE d.defaclobjtype WHEN 'r' THEN 'table' WHEN 'S' THEN 'sequence' WHEN 'f' THEN 'function' WHEN 'T' THEN 'type' WHEN 'n' THEN 'schema' ELSE d.defaclobjtype::text END,
           'acl', (:acl_pre d.defaclacl :acl_post),
           'revokes_public', (EXISTS (SELECT 1 FROM aclexplode(acldefault(d.defaclobjtype, d.defaclrole)) b WHERE b.grantee = 0)
                              AND NOT EXISTS (SELECT 1 FROM aclexplode(d.defaclacl) b WHERE b.grantee = 0)))
           ORDER BY r.rolname, n.nspname NULLS FIRST, d.defaclobjtype), '[]') AS default_acls
FROM pg_default_acl d
JOIN pg_roles r ON r.oid = d.defaclrole
LEFT JOIN pg_namespace n ON n.oid = d.defaclnamespace
WHERE d.defaclnamespace = 0 OR (n.nspname ~ ANY(:'inc_re'::text[]) AND n.nspname !~ ALL(:'exc_re'::text[])) \gset

-- foreign data wrappers
SELECT coalesce(json_agg(json_build_object(
           'name', w.fdwname, 'owner', o.rolname, 'options', w.fdwoptions,
           'acl', (:acl_pre coalesce(w.fdwacl, acldefault('F', w.fdwowner)) :acl_post)) ORDER BY w.fdwname), '[]') AS fdws
FROM pg_foreign_data_wrapper w
JOIN pg_roles o ON o.oid = w.fdwowner \gset

-- foreign servers
SELECT coalesce(json_agg(json_build_object(
           'name', s.srvname, 'owner', o.rolname, 'wrapper', w.fdwname, 'type', s.srvtype, 'version', s.srvversion, 'options', s.srvoptions,
           'acl', (:acl_pre coalesce(s.srvacl, acldefault('S', s.srvowner)) :acl_post)) ORDER BY s.srvname), '[]') AS fservers
FROM pg_foreign_server s
JOIN pg_roles o ON o.oid = s.srvowner
JOIN pg_foreign_data_wrapper w ON w.oid = s.srvfdw \gset

-- user mappings, through the view that hides what the login may not see. pg_user_mappings shows the options only to the
-- mapped role (with USAGE on the server), the server owner (for PUBLIC mappings) and superusers: options_visible repeats that rule,
-- so "no options" and "hidden" can be told apart. The password inside the options is never read when it is hidden.
SELECT coalesce(json_agg(json_build_object(
           'server', um.srvname, 'local', CASE WHEN um.umuser = 0 THEN 'PUBLIC' ELSE um.usename END, 'server_owner', o.rolname,
           'options_visible', ((um.umuser <> 0 AND um.usename = current_user AND (pg_has_role(s.srvowner, 'USAGE') OR has_server_privilege(s.oid, 'USAGE')))
                               OR (um.umuser = 0 AND pg_has_role(s.srvowner, 'USAGE'))
                               OR (SELECT r.rolsuper FROM pg_roles r WHERE r.rolname = current_user)),
           'options', um.umoptions) ORDER BY um.srvname, um.usename), '[]') AS user_mappings
FROM pg_user_mappings um
JOIN pg_foreign_server s ON s.oid = um.srvid
JOIN pg_roles o ON o.oid = s.srvowner \gset

-- foreign tables and the server each one points to
SELECT coalesce(json_agg(json_build_object(
           'schema', n.nspname, 'name', c.relname, 'owner', o.rolname, 'kind', 'foreign_table',
           'server', s.srvname, 'options', ft.ftoptions,
           'acl', (:acl_pre coalesce(c.relacl, acldefault('r', c.relowner)) :acl_post))
           ORDER BY n.nspname, c.relname), '[]') AS foreign_tables
FROM pg_foreign_table ft
JOIN pg_class c ON c.oid = ft.ftrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
JOIN pg_roles o ON o.oid = c.relowner
JOIN pg_foreign_server s ON s.oid = ft.ftserver
WHERE n.nspname ~ ANY(:'inc_re'::text[]) AND n.nspname !~ ALL(:'exc_re'::text[])
  AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.classid = 'pg_class'::regclass AND d.objid = c.oid AND d.deptype = 'e') \gset

SELECT json_build_object(
    'schemas', :'schemas'::json, 'hidden_schemas', :'hidden_schemas'::json, 'relations', :'relations'::json, 'col_privs', :'col_privs'::json,
    'functions', :'functions'::json, 'types', :'types'::json, 'languages', :'languages'::json,
    'policies', :'policies'::json, 'default_acls', :'default_acls'::json,
    'fdws', :'fdws'::json, 'fservers', :'fservers'::json, 'user_mappings', :'user_mappings'::json,
    'foreign_tables', :'foreign_tables'::json);

COMMIT;
