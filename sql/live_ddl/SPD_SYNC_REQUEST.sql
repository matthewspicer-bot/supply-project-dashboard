-- Live definition of SNORKEL_DB.STRATEGY.SPD_SYNC_REQUEST, read with GET_DDL on 12/14/2026 (Pacific time). A record of what is installed, not a script the night runs.
-- Tables: structure only, no rows. To change the object, edit this file, run it with ~/run_sql_file.py, and commit.
CREATE OR REPLACE PROCEDURE SNORKEL_DB.STRATEGY.SPD_SYNC_REQUEST("DECISIONS" VARCHAR, "NOTE" VARCHAR)
RETURNS VARCHAR
LANGUAGE SQL
EXECUTE AS OWNER
AS '
begin
  if (try_parse_json(:DECISIONS) is null) then return ''bad decisions''; end if;
  delete from SNORKEL_DB.STRATEGY.SPD_DECISIONS_SAVED;
  insert into SNORKEL_DB.STRATEGY.SPD_DECISIONS_SAVED select try_parse_json(:DECISIONS), current_timestamp(), current_user();
  if (:NOTE = ''sync'') then insert into SNORKEL_DB.STRATEGY.SPD_SYNC_REQ select current_timestamp(), current_user(), :NOTE; return ''saved; sync queued''; end if;
  return ''saved'';
end
';
