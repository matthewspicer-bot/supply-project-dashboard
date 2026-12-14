# /// script
# dependencies = ["pandas","pytz"]
# ///
"""One-off objects for the Slack codename search task: where its suggestions land, and the only procedure it may call."""
import sys, os
sys.path.insert(0, os.path.expanduser('~')); import sfconn
S = 'SNORKEL_DB.STRATEGY.'
stmts = [
 f"create table if not exists {S}SPD_CODE_SUGGEST_IN (rec_id string, suggestion string, why string, saved_at timestamp_ltz, saved_by string)",
 f"""create or replace view {S}SPD_CODE_NEEDED comment = 'Supply Project Dashboard: Airtable projects with no codename and no suggestion yet. Read by the Claude codename search task.' as
select p.rec_id, max(p.use_case) use_case, max(p.status) status, max(p.owner) owner
from {S}SPD_PROJ p left join {S}SPD_CODE_SUGGEST_IN s on s.rec_id = p.rec_id
where not p.has_code and s.rec_id is null group by 1""",
 f"""create or replace procedure {S}SPD_CODE_SUGGEST_SAVE(SUGGESTIONS string)
returns string language sql execute as owner as
$$
declare n number default 0;
begin
  if (try_parse_json(:SUGGESTIONS) is null or not is_array(try_parse_json(:SUGGESTIONS))) then return 'bad input: send a JSON array'; end if;
  merge into {S}SPD_CODE_SUGGEST_IN t using (
    select f.value:rec_id::string rec_id, trim(left(f.value:suggestion::string, 60)) suggestion, trim(left(f.value:why::string, 300)) why
    from lateral flatten(input => try_parse_json(:SUGGESTIONS)) f
    where f.value:rec_id::string in (select rec_id from {S}SPD_PROJ where not has_code) and length(trim(f.value:suggestion::string)) between 2 and 60
    qualify row_number() over (partition by f.value:rec_id::string order by f.index) = 1) s
  on t.rec_id = s.rec_id
  when matched then update set suggestion = s.suggestion, why = s.why, saved_at = current_timestamp(), saved_by = current_user()
  when not matched then insert values (s.rec_id, s.suggestion, s.why, current_timestamp(), current_user());
  n := sqlrowcount;
  return 'saved ' || n || ' suggestion(s)';
end
$$""",
 f'grant usage on procedure {S}SPD_CODE_SUGGEST_SAVE(string) to role "SNOWFLAKE-TRANSFORMER"',
 f'grant select on view {S}SPD_CODE_NEEDED to role "SNOWFLAKE-TRANSFORMER"',
 f"""call {S}SPD_CODE_SUGGEST_SAVE('[{{"rec_id":"recDOESNOTEXIST","suggestion":"Test Name","why":"test"}}]')""",
 f"select count(*) from {S}SPD_CODE_SUGGEST_IN", f"select count(*) from {S}SPD_CODE_NEEDED",
]
for st in stmts:
    r = sfconn.query(st); print(st[:70].replace('\n', ' '), '->', str(r.iloc[0, 0])[:80] if len(r) else '')
