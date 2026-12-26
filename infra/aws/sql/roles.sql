-- Run once as the RDS admin through an SSM tunnel, before the first migration.
-- Set both passwords afterwards with \password so they are never in a file.
\set ON_ERROR_STOP on
BEGIN;
CREATE ROLE techcards_migrator LOGIN;
CREATE ROLE techcards_app LOGIN;

REVOKE ALL ON DATABASE techcards FROM PUBLIC;
GRANT CONNECT ON DATABASE techcards TO techcards_migrator, techcards_app;

REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT USAGE, CREATE ON SCHEMA public TO techcards_migrator;
GRANT USAGE ON SCHEMA public TO techcards_app;

-- Tables created by migrations become readable and writable by the API role.
GRANT techcards_migrator TO CURRENT_USER;
ALTER DEFAULT PRIVILEGES FOR ROLE techcards_migrator IN SCHEMA public
  GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO techcards_app;
ALTER DEFAULT PRIVILEGES FOR ROLE techcards_migrator IN SCHEMA public
  GRANT USAGE, SELECT ON SEQUENCES TO techcards_app;
COMMIT;
