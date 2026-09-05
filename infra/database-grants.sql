-- Run as the database administrator; on Aiven, first claim public with aiven_extras.
-- Keep database ownership with the administrator, not either application login.
GRANT api, atlas TO CURRENT_USER WITH INHERIT TRUE;
GRANT api, atlas TO CURRENT_USER WITH SET TRUE;

DO $$
BEGIN
  EXECUTE format('REVOKE ALL ON DATABASE %I FROM PUBLIC, api, atlas', current_database());
  EXECUTE format('GRANT CONNECT, TEMPORARY ON DATABASE %I TO atlas', current_database());
  EXECUTE format('GRANT CONNECT ON DATABASE %I TO api', current_database());
END;
$$;

REVOKE ALL ON SCHEMA public FROM PUBLIC, api;
GRANT USAGE ON SCHEMA public TO api;
GRANT CREATE, USAGE ON SCHEMA public TO atlas;

-- Precreate the revision schema so atlas needs no database-wide CREATE privilege.
CREATE SCHEMA IF NOT EXISTS atlas_schema_revisions AUTHORIZATION atlas;
REVOKE ALL ON SCHEMA atlas_schema_revisions FROM PUBLIC, api;

-- Cover existing objects and future objects created by Atlas.
GRANT DELETE, INSERT, SELECT, UPDATE ON ALL TABLES IN SCHEMA public TO api;

ALTER DEFAULT PRIVILEGES
FOR ROLE atlas
IN SCHEMA public
GRANT DELETE, INSERT, SELECT, UPDATE ON TABLES TO api;
