-- Live definition of SNORKEL_DB.STRATEGY.SPD_PULL_WAIT, read with GET_DDL on 12/14/2026 (Pacific time). A record of what is installed, not a script the night runs.
-- Tables: structure only, no rows. To change the object, edit this file, run it with ~/run_sql_file.py, and commit.
CREATE OR REPLACE PROCEDURE SNORKEL_DB.STRATEGY.SPD_PULL_WAIT()
RETURNS VARCHAR
LANGUAGE SQL
COMMENT='Supply Project Dashboard refresh: asks the build service for a fresh Airtable project list, then waits up to 4 minutes for it before the mapping step runs.'
EXECUTE AS OWNER
AS '
declare
  t0 timestamp_ntz default sysdate();
  got timestamp_ntz;
begin
  copy into @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/out/_pullreq.csv from (select current_timestamp()::string)
    file_format = (type = csv compression = none) single = true overwrite = true header = false;
  for i in 1 to 48 do
    call system$wait(5);
    select max(metadata$file_last_modified) into :got
      from @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/in/airtable_projects.csv (file_format => ''SNORKEL_DB.STRATEGY.CODEX_TEXT_NO_COMPRESSION'');
    if (got > t0) then
      return ''Airtable list refreshed'';
    end if;
  end for;
  return ''Airtable pull did not finish in 4 minutes; the earlier list was used'';
end
';
