create or replace view SNORKEL_DB.STRATEGY.SPD_UPCOMING_SHOW_V as
with d as (
  select name, min(iff(hours_if_won > 0, week_start_date, null)) start_wk, round(max(iff(hours > 0, experts * hours_if_won / hours, null))) peak, round(sum(hours_if_won)) hrs
  from SNORKEL_DB.STRATEGY.F2_DEAL_DEMAND group by 1)
select p.key, p.bucket, p.sort, p.kind, coalesce(p.name_override, u.name, p.deal_name, o.name, p.key) name, coalesce(p.pod_override, u.pod, dd.pod) pod,
       coalesce(u.start_wk, d.start_wk::string) start_wk, coalesce(u.peak, d.peak) peak, coalesce(u.hrs, d.hrs) hrs,
       (select max(w0) from SNORKEL_DB.STRATEGY.SPD_UPCOMING) w0, (select max(w1) from SNORKEL_DB.STRATEGY.SPD_UPCOMING) w1, (select max(asof) from SNORKEL_DB.STRATEGY.SPD_UPCOMING) asof,
       -- 12/4: every name this row goes by (forecast project, code name and line name, Salesforce deal name), joined with a pipe. The nightly Slack task
       -- uses them to copy the note of this row to the dashboard project it becomes (same code name or use case name).
       array_to_string(array_distinct(array_construct_compact(u.fc_project, u.fc_codename, u.fc_name, u.name, p.deal_name)), ' | ') names
from SNORKEL_DB.STRATEGY.SPD_UPCOMING_PICK p
left join SNORKEL_DB.STRATEGY.SPD_UPCOMING u on p.kind = 'other' and u.key = p.key
-- 12/4: a picked row keeps its name when the forecast drops it to zero hours (the Agents Last Exam full version on 12/3 left the name empty and the page would not load)
left join (select key, max(name) name from SNORKEL_DB.STRATEGY.SPD_OTHER_RAMP group by 1) o on o.key = p.key
left join d on p.kind = 'deal' and d.name = p.deal_name
left join (select name, max(pod) pod from SNORKEL_DB.STRATEGY.F2_DEAL_DEMAND group by 1) dd on p.kind = 'deal' and dd.name = p.deal_name;
select key, kind, name, pod, start_wk, peak, hrs from SNORKEL_DB.STRATEGY.SPD_UPCOMING_SHOW_V order by bucket desc, sort;
