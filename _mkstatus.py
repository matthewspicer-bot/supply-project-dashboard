# /// script
# dependencies = ["pandas","pytz"]
# ///
"""Status procedure for the morning Slack message: last run of each nightly step, plus the last Snowflake task result and error text."""
import sys, os
sys.path.insert(0, os.path.expanduser('~')); import sfconn
S = 'SNORKEL_DB.STRATEGY.'
stmts = [
 f"""create or replace procedure {S}SPD_STATUS()
returns string language sql execute as owner as
$$
declare out string;
begin
  select listagg(line, '\\n') within group (order by ord) into :out from (
    select 1 ord, 'Airtable pull: last ' || coalesce(to_varchar(convert_timezone('America/Los_Angeles', max(pulled_at::timestamp_tz)), 'MM/DD HH12:MI AM') || ' PT', 'never') || ', ' || count(*) || ' projects' line from {S}SPD_AT_PROJECTS
    union all
    select 2, 'Step ' || step || ': last finished ' || to_varchar(convert_timezone('America/Los_Angeles', max(at)), 'MM/DD HH12:MI AM') || ' PT (' || max_by(note, at) || ')' from {S}SPD_RUNLOG where step in ('mapping','numbers','unload') group by step
    union all
    select 3, 'Task ' || name || ': ' || state || ' at ' || to_varchar(convert_timezone('America/Los_Angeles', coalesce(completed_time, scheduled_time)), 'MM/DD HH12:MI AM') || ' PT' || coalesce(' ERROR: ' || left(error_message, 300), '')
    from (select name, state, error_message, completed_time, scheduled_time from table({S[:-10]}.information_schema.task_history(scheduled_time_range_start => dateadd(hour, -30, current_timestamp()), result_limit => 1000))
          where name in ('SPD_MAPPING_TASK','SPD_NUMBERS_TASK','SPD_UNLOAD_TASK') and state in ('SUCCEEDED','FAILED','CANCELLED','SKIPPED')
          qualify row_number() over (partition by name order by scheduled_time desc) = 1));
  return out;
end
$$""",
 f'grant usage on procedure {S}SPD_STATUS() to role "SNOWFLAKE-TRANSFORMER"',
 f"call {S}SPD_STATUS()",
]
for st in stmts:
    r = sfconn.query(st); print(st[:60].replace('\n', ' '), '->', str(r.iloc[0, 0])[:1500] if len(r) else '')
