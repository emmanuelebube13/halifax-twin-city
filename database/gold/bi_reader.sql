-- =====================================================================
-- Halifax Digital Twin - Gold layer read-only BI role
--
-- Purpose:
--   Creates the non-login role `bi_reader` with read-only analytical defaults
--   and access limited strictly to `gold` (and PostGIS helpers in `public`).
--   Access to `bronze` and `silver` is explicitly revoked.
--
-- Usage (idempotent; safe to run repeatedly, contains NO passwords):
--   psql -h localhost -p 5433 -U postgres -d halifax_twin -f database/gold/bi_reader.sql
--
-- Optional login user setup (run interactively in psql so no password ever
-- touches a script, command history, or repository file):
--   CREATE ROLE halifax_bi WITH LOGIN IN ROLE bi_reader;
--   \password halifax_bi
--
-- Power BI Desktop, Metabase OSS, Superset, QGIS, and DuckDB notebooks should
-- connect as `halifax_bi` (inheriting `bi_reader`), never as `postgres`.
-- =====================================================================

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'bi_reader') THEN
        CREATE ROLE bi_reader NOLOGIN;
    END IF;
END
$$;

-- Safe analytical session defaults.
ALTER ROLE bi_reader SET default_transaction_read_only = on;
ALTER ROLE bi_reader SET statement_timeout = '30s';
ALTER ROLE bi_reader SET TimeZone = 'America/Halifax';

-- Explicitly deny raw Bronze and conformed 3NF Silver schemas.
REVOKE ALL ON SCHEMA bronze, silver FROM bi_reader;
REVOKE ALL ON ALL TABLES IN SCHEMA bronze, silver FROM bi_reader;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA bronze, silver FROM bi_reader;

-- Grant read-only access to Gold and PostGIS functions in public.
GRANT USAGE ON SCHEMA gold, public TO bi_reader;
GRANT SELECT ON ALL TABLES IN SCHEMA gold TO bi_reader;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA gold TO bi_reader;

-- Ensure future dbt Gold builds remain readable by bi_reader.
ALTER DEFAULT PRIVILEGES IN SCHEMA gold GRANT SELECT ON TABLES TO bi_reader;
