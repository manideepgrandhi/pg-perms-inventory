-- lib/ping.sql - proves the login can connect to a database (no data is read).
BEGIN READ ONLY;
SELECT 'ok';
COMMIT;
