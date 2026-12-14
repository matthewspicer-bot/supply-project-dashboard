-- Live definition of SNORKEL_DB.STRATEGY.SPD_CODE_SUGGEST_SAVE, read with GET_DDL on 12/14/2026 (Pacific time). A record of what is installed, not a script the night runs.
-- Tables: structure only, no rows. To change the object, edit this file, run it with ~/run_sql_file.py, and commit.
CREATE OR REPLACE PROCEDURE SNORKEL_DB.STRATEGY.SPD_CODE_SUGGEST_SAVE("SUGGESTIONS" VARCHAR)
RETURNS VARCHAR
LANGUAGE SQL
EXECUTE AS OWNER
AS '
declare n number default 0;
begin
  if (try_parse_json(:SUGGESTIONS) is null or not is_array(try_parse_json(:SUGGESTIONS))) then return ''bad input: send a JSON array''; end if;
  merge into SNORKEL_DB.STRATEGY.SPD_CODE_SUGGEST_IN t using (
    select f.value:rec_id::string rec_id, trim(left(f.value:suggestion::string, 60)) suggestion, trim(left(f.value:why::string, 300)) why
    from lateral flatten(input => try_parse_json(:SUGGESTIONS)) f
    where f.value:rec_id::string in (select rec_id from SNORKEL_DB.STRATEGY.SPD_PROJ where not has_code) and length(trim(f.value:suggestion::string)) between 2 and 60
    qualify row_number() over (partition by f.value:rec_id::string order by f.index) = 1) s
  on t.rec_id = s.rec_id
  when matched then update set suggestion = s.suggestion, why = s.why, saved_at = current_timestamp(), saved_by = current_user()
  when not matched then insert values (s.rec_id, s.suggestion, s.why, current_timestamp(), current_user());
  n := sqlrowcount;
  return ''saved '' || n || '' suggestion(s)'';
end
';
