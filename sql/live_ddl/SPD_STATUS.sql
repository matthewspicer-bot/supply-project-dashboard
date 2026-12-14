-- Live definition of SNORKEL_DB.STRATEGY.SPD_STATUS, read with GET_DDL on 12/14/2026 (Pacific time). A record of what is installed, not a script the night runs.
-- Tables: structure only, no rows. To change the object, edit this file, run it with ~/run_sql_file.py, and commit.
CREATE OR REPLACE PROCEDURE SNORKEL_DB.STRATEGY.SPD_STATUS()
RETURNS VARCHAR
LANGUAGE SQL
EXECUTE AS OWNER
AS '
declare out string;
begin
  select listagg(line, ''\\n'') within group (order by ord) into :out from (
    select 1 ord, ''Airtable pull: last '' || coalesce(to_varchar(convert_timezone(''America/Los_Angeles'', max(pulled_at::timestamp_tz)), ''MM/DD HH12:MI AM'') || '' PT'', ''never'') || '', '' || count(*) || '' projects'' line from SNORKEL_DB.STRATEGY.SPD_AT_PROJECTS
    union all
    select 2, ''Step '' || step || '': last finished '' || to_varchar(convert_timezone(''America/Los_Angeles'', max(at)), ''MM/DD HH12:MI AM'') || '' PT ('' || max_by(note, at) || '')'' from SNORKEL_DB.STRATEGY.SPD_RUNLOG where step in (''mapping'',''numbers'',''unload'') group by step
    union all
    select 3, ''Task '' || name || '': '' || state || '' at '' || to_varchar(convert_timezone(''America/Los_Angeles'', coalesce(completed_time, scheduled_time)), ''MM/DD HH12:MI AM'') || '' PT'' || coalesce('' ERROR: '' || left(error_message, 300), '''')
    from (select name, state, error_message, completed_time, scheduled_time from table(SNORKEL_DB.information_schema.task_history(scheduled_time_range_start => dateadd(hour, -30, current_timestamp()), result_limit => 1000))
          where name in (''SPD_MAPPING_TASK'',''SPD_NUMBERS_TASK'',''SPD_UNLOAD_TASK'') and state in (''SUCCEEDED'',''FAILED'',''CANCELLED'',''SKIPPED'')
          qualify row_number() over (partition by name order by scheduled_time desc) = 1));
  return out;
end
';
