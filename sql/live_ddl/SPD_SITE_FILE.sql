-- Live definition of SNORKEL_DB.STRATEGY.SPD_SITE_FILE, read with GET_DDL on 12/14/2026 (Pacific time). A record of what is installed, not a script the night runs.
-- Tables: structure only, no rows. To change the object, edit this file, run it with ~/run_sql_file.py, and commit.
CREATE OR REPLACE PROCEDURE SNORKEL_DB.STRATEGY.SPD_SITE_FILE("NAME" VARCHAR)
RETURNS VARIANT
LANGUAGE SQL
COMMENT='Supply Project Dashboard: returns one built site file (status.json, db_current.json, db_main.json, db_ecs<n>.json) so the page can load a fresh build at once.'
EXECUTE AS OWNER
AS '
declare
  rs resultset;
  v variant;
begin
  if (not regexp_like(:NAME, ''^(status|db_current|db_main|db_ecs[0-9]{1,2})[.]json$'')) then
    return object_construct(''error'', ''unknown file'');
  end if;
  rs := (execute immediate ''select $1 v from @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/site/'' || :NAME || '' (file_format => ''''SNORKEL_DB.STRATEGY.SPD_JSON_FF'''')'');
  let c cursor for rs;
  for r in c do
    v := r.v;
  end for;
  return v;
end
';
