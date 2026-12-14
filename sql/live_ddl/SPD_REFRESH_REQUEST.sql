-- Live definition of SNORKEL_DB.STRATEGY.SPD_REFRESH_REQUEST, read with GET_DDL on 12/14/2026 (Pacific time). A record of what is installed, not a script the night runs.
-- Tables: structure only, no rows. To change the object, edit this file, run it with ~/run_sql_file.py, and commit.
CREATE OR REPLACE PROCEDURE SNORKEL_DB.STRATEGY.SPD_REFRESH_REQUEST()
RETURNS VARCHAR
LANGUAGE SQL
COMMENT='Supply Project Dashboard Refresh button: queues a full rebuild (Airtable list, Snowflake steps, page build) without touching saved approval decisions.'
EXECUTE AS OWNER
AS '
begin
  insert into SNORKEL_DB.STRATEGY.SPD_SYNC_REQ select current_timestamp(), current_user(), ''refresh'';
  return ''queued'';
end
';
