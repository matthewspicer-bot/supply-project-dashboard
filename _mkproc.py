# /// script
# dependencies = ["pandas","pytz"]
# ///
"""One-off objects for the approvals tab: the procedure the page calls, the request stream, and the 'Sync now' task chain."""
import sys, os
sys.path.insert(0, os.path.expanduser('~')); import sfconn
S = 'SNORKEL_DB.STRATEGY.'; ST = '@SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/sql/'
stmts = [
 f"create table if not exists {S}SPD_DECISIONS_SAVED (decisions variant, saved_at timestamp_ltz, saved_by string)",
 f"create or replace table {S}SPD_SYNC_REQ (requested_at timestamp_ltz, requested_by string, note string)",
 f"create table if not exists {S}SPD_SYNC_LOG (requested_at timestamp_ltz, requested_by string, note string, picked_up_at timestamp_ltz)",
 f"""create or replace procedure {S}SPD_SYNC_REQUEST(DECISIONS string, NOTE string)
returns string language sql execute as owner as
$$
begin
  if (try_parse_json(:DECISIONS) is null) then return 'bad decisions'; end if;
  delete from {S}SPD_DECISIONS_SAVED;
  insert into {S}SPD_DECISIONS_SAVED select try_parse_json(:DECISIONS), current_timestamp(), current_user();
  if (:NOTE = 'sync') then insert into {S}SPD_SYNC_REQ select current_timestamp(), current_user(), :NOTE; return 'saved; sync queued'; end if;
  return 'saved';
end
$$""",
 f'grant usage on procedure {S}SPD_SYNC_REQUEST(string, string) to role "SNOWFLAKE-TRANSFORMER"',
 f"create or replace stream {S}SPD_SYNC_REQ_STREAM on table {S}SPD_SYNC_REQ append_only = true",
 f"alter task if exists {S}SPD_SYNC_TASK suspend",
 f"""create or replace task {S}SPD_SYNC_TASK warehouse = BI_WH schedule = '1 MINUTE'
  comment = 'Supply Project Dashboard: starts the chain when the Sync now button on the approvals tab queues a request.'
  when system$stream_has_data('{S}SPD_SYNC_REQ_STREAM')
  as insert into {S}SPD_SYNC_LOG select requested_at, requested_by, note, current_timestamp() from {S}SPD_SYNC_REQ_STREAM""",
 f"create or replace task {S}SPD_SYNC_MAPPING_TASK warehouse = BI_WH after {S}SPD_SYNC_TASK as EXECUTE IMMEDIATE FROM {ST}mapping.sql",
 f"create or replace task {S}SPD_SYNC_NUMBERS_TASK warehouse = BI_WH after {S}SPD_SYNC_MAPPING_TASK as EXECUTE IMMEDIATE FROM {ST}numbers.sql",
 f"create or replace task {S}SPD_SYNC_UNLOAD_TASK warehouse = BI_WH after {S}SPD_SYNC_NUMBERS_TASK as EXECUTE IMMEDIATE FROM {ST}unload.sql",
 f"alter task {S}SPD_SYNC_UNLOAD_TASK resume", f"alter task {S}SPD_SYNC_NUMBERS_TASK resume", f"alter task {S}SPD_SYNC_MAPPING_TASK resume", f"alter task {S}SPD_SYNC_TASK resume",
 f"insert into {S}SPD_DECISIONS_SAVED select parse_json('{{}}'), current_timestamp(), 'seed' where not exists (select 1 from {S}SPD_DECISIONS_SAVED)",
 f"drop table if exists {S}SPD_CONN_TEST",
]
for st in stmts:
    r = sfconn.query(st); print(st[:70].replace('\n', ' '), '->', str(r.iloc[0, 0])[:60] if len(r) else '')
