create or replace table SNORKEL_DB.STRATEGY.SPD_UPCOMING as
with s as (select project, nullif(trim(codename),'') codename, line_name name, nullif(trim(pod),'') pod, week_start_date week_of, need_hours hours, need_experts ecs
           from SNORKEL_DB.STRATEGY.F2_COVERAGE_WEEK where kind='other'),
r as (select min(week_start_date)::string w0, max(week_start_date)::string w1, to_varchar(convert_timezone('America/Los_Angeles', max(loaded_at)), 'YYYY-MM-DD HH24:MI:SS') asof from SNORKEL_DB.STRATEGY.F2_COVERAGE_WEEK),
wk as (select project, week_of, sum(ecs) ecs from s group by 1,2),
g as (select s.project, max(s.codename) codename, max(s.name) name, max(s.pod) pod, min(iff(s.hours>0, s.week_of, null))::string start_wk, round(max(wk.ecs)) peak, round(sum(s.hours)) hrs,
             iff(s.project ilike 'other:%', substr(s.project, 7), trim(regexp_replace(lower(s.project),'[^a-z0-9]+','-'),'-')) slug
      from s join wk on wk.project=s.project and wk.week_of=s.week_of group by s.project),
k as (select lower(c.codename) codename, max(k.pkey) pkey from SNORKEL_DB.STRATEGY.SPD_CODENAMES c join SNORKEL_DB.STRATEGY.SPD_KEYS k on k.rec_id=c.rec_id group by 1)
select coalesce(o.key, k.pkey, 'up_'||regexp_replace(g.slug,'-','_')) key, coalesce(o.name, g.name) name, g.pod, g.start_wk, g.peak, g.hrs, r.w0, r.w1, r.asof,
       g.project fc_project, g.codename fc_codename, g.name fc_name   -- 12/4: the names the forecast uses, so a note can follow this row when it becomes a dashboard project
from g cross join r left join SNORKEL_DB.STRATEGY.SPD_OTHER_RAMP o on trim(regexp_replace(lower(o.project),'[^a-z0-9]+','-'),'-') = g.slug
left join k on k.codename = lower(g.codename)
where g.hrs > 0 and g.project not in (select project from SNORKEL_DB.STRATEGY.SPD_FCST_MATCH);
create or replace view SNORKEL_DB.STRATEGY.SPD_UPCOMING_SHOW_V as
with d as (
  select name, min(iff(hours_if_won > 0, week_start_date, null)) start_wk, round(max(iff(hours > 0, experts * hours_if_won / hours, null))) peak, round(sum(hours_if_won)) hrs
  from SNORKEL_DB.STRATEGY.F2_DEAL_DEMAND group by 1)
select p.key, p.bucket, p.sort, p.kind, coalesce(p.name_override, u.name, p.deal_name) name, coalesce(p.pod_override, u.pod, dd.pod) pod,
       coalesce(u.start_wk, d.start_wk::string) start_wk, coalesce(u.peak, d.peak) peak, coalesce(u.hrs, d.hrs) hrs,
       (select max(w0) from SNORKEL_DB.STRATEGY.SPD_UPCOMING) w0, (select max(w1) from SNORKEL_DB.STRATEGY.SPD_UPCOMING) w1, (select max(asof) from SNORKEL_DB.STRATEGY.SPD_UPCOMING) asof,
       -- 12/4: every name this row goes by (forecast project, code name and line name, Salesforce deal name), joined with a pipe. The nightly Slack task
       -- uses them to copy the note of this row to the dashboard project it becomes (same code name or use case name).
       array_to_string(array_distinct(array_construct_compact(u.fc_project, u.fc_codename, u.fc_name, u.name, p.deal_name)), ' | ') names
from SNORKEL_DB.STRATEGY.SPD_UPCOMING_PICK p
left join SNORKEL_DB.STRATEGY.SPD_UPCOMING u on p.kind = 'other' and u.key = p.key
left join d on p.kind = 'deal' and d.name = p.deal_name
left join (select name, max(pod) pod from SNORKEL_DB.STRATEGY.F2_DEAL_DEMAND group by 1) dd on p.kind = 'deal' and dd.name = p.deal_name;
select key, kind, names from SNORKEL_DB.STRATEGY.SPD_UPCOMING_SHOW_V order by bucket desc, sort;
select count(*) n_upcoming_all from SNORKEL_DB.STRATEGY.SPD_UPCOMING;
