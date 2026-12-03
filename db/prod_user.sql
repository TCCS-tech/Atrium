-- Run connected to the target database (e.g. myapp_development), not to 'postgres',
-- so default privileges attach to the right DB.

BEGIN;

-- Login role for the Rails app
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'atrium') THEN
    CREATE ROLE atrium LOGIN PASSWORD 'password';
  ELSE
    ALTER ROLE atrium WITH LOGIN PASSWORD 'password';
  END IF;
END
$$;

-- Schema
CREATE SCHEMA IF NOT EXISTS atrium AUTHORIZATION atrium;

-- Database-level
GRANT CONNECT ON DATABASE current_database() TO atrium;
GRANT TEMP ON DATABASE current_database() TO atrium;

-- Schema usage + create objects
GRANT USAGE, CREATE ON SCHEMA atrium TO atrium;

-- Existing objects
GRANT ALL PRIVILEGES ON ALL TABLES    IN SCHEMA atrium TO atrium;
GRANT ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA atrium TO atrium;
GRANT ALL PRIVILEGES ON ALL FUNCTIONS IN SCHEMA atrium TO atrium;

-- Future objects created by this session / by a superuser running migrations
ALTER DEFAULT PRIVILEGES IN SCHEMA atrium
  GRANT ALL PRIVILEGES ON TABLES    TO atrium;
ALTER DEFAULT PRIVILEGES IN SCHEMA atrium
  GRANT ALL PRIVILEGES ON SEQUENCES TO atrium;
ALTER DEFAULT PRIVILEGES IN SCHEMA atrium
  GRANT ALL PRIVILEGES ON FUNCTIONS TO atrium;

-- If you still create objects as postgres, also pin defaults for that role:
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA atrium
  GRANT ALL PRIVILEGES ON TABLES    TO atrium;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA atrium
  GRANT ALL PRIVILEGES ON SEQUENCES TO atrium;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA atrium
  GRANT ALL PRIVILEGES ON FUNCTIONS TO atrium;

-- App should resolve unqualified names in atrium first
ALTER ROLE atrium SET search_path TO atrium, public;

-- Optional: keep public usable for extensions (pgcrypto, plpgsql, etc.)
GRANT USAGE ON SCHEMA public TO atrium;

COMMIT;
