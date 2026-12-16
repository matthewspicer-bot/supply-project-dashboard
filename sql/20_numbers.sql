-- SPD_NUMBERS_TASK. Dashboard numbers from mapped pipelines only. Runs after the tracker's own chain (05:15 ET), so MS_XW_F and the plan tables are fresh.
-- 12/2 (Matt): the page can also show the trailing 7 days = the 7 full Pacific days before today.
-- 12/10 (Matt): plan figures for the trailing 7 days are the CURRENT week's plan (Monday of today's week, Pacific), so the view compares recent activity with what is asked for now.
--   Was: the week holding most of the 7 days (usually last week). The last-reporting-week view (wk0) is unchanged.
create or replace table SNORKEL_DB.STRATEGY.SPD_WEEK as with t as (select convert_timezone('America/Los_Angeles', current_timestamp())::date d)
select dateadd(day, -7, date_trunc('week', d)) wk0, current_timestamp() run_at, dateadd(day, -7, d) t7_from, dateadd(day, -1, d) t7_to, date_trunc('week', d) t7_plan_wk from t;
-- keep every plan week ever seen: the tracker's plan table drops past weeks when it rolls
delete from SNORKEL_DB.STRATEGY.SPD_PLAN_HIST where week_start_date >= (select min(week_start_date) from SNORKEL_DB.STRATEGY.MS_PLAN_LONG_T7);
insert into SNORKEL_DB.STRATEGY.SPD_PLAN_HIST select codename, plan_domain, dimension, week_start_date, sum(qty), current_timestamp() from SNORKEL_DB.STRATEGY.MS_PLAN_LONG_T7 where dimension in ('EC Headcount','Datapoints') group by 1,2,3,4;

create or replace table SNORKEL_DB.STRATEGY.MS_PD_PROJ as
select coalesce(max(k.pkey), min(lower(p.rec_id))) pkey, p.codename tracker, null::string plat
from SNORKEL_DB.STRATEGY.SPD_PROJ p left join SNORKEL_DB.STRATEGY.SPD_KEYS k on k.rec_id=p.rec_id group by 2;

-- 12/2 (Matt): no hand list. Any project whose plans (current or earlier) list two or more domains gets the AI domain pass.
-- The five hand-written lists (MS_PD_CATS_HAND, some with notes that help the AI) are kept and topped up with any plan domain they miss.
-- Whole Company Simulations is left out: it is counted from Hollie Wright's Airtable, not the platform.
create or replace table SNORKEL_DB.STRATEGY.MS_PD_CATS as
with pd as (select j.pkey, h.plan_domain d from SNORKEL_DB.STRATEGY.MS_PD_PROJ j join SNORKEL_DB.STRATEGY.SPD_PLAN_HIST h on h.codename=j.tracker where h.qty > 0 and h.plan_domain is not null
            union select j.pkey, t.plan_domain from SNORKEL_DB.STRATEGY.MS_PD_PROJ j join SNORKEL_DB.STRATEGY.MS_PLAN_DOMAINS_T7 t on t.codename=j.tracker where t.plan_domain is not null),
hand as (select c.pkey, f.value v, f.value:label::string lab from SNORKEL_DB.STRATEGY.MS_PD_CATS_HAND c, lateral flatten(input=>c.cats) f where c.pkey in (select pkey from SNORKEL_DB.STRATEGY.MS_PD_PROJ)),
elig as (select pkey from pd group by 1 having count(distinct d) >= 2 union select distinct pkey from hand),
items as (select h.pkey, h.v, h.lab from hand h join elig e on e.pkey=h.pkey
          union all select pd.pkey, object_construct('label', pd.d), pd.d from pd join elig e on e.pkey=pd.pkey where not exists (select 1 from hand h where h.pkey=pd.pkey and lower(h.lab)=lower(pd.d))
          union all select e.pkey, object_construct('label', 'None of these', 'description', 'No listed domain fits'), 'None of these' from elig e where not exists (select 1 from hand h where h.pkey=e.pkey and h.lab='None of these'))
select pkey, array_agg(v) within group (order by iff(lab='None of these', 1, 0), lab) cats from items where pkey <> 'mosaic' group by 1;

-- Pods and the upcoming-projects list come from the forecast in Snowflake. 12/13: Forecast 2.0 is retired; read the production AIN Forecast v3 tables
-- (COWORK_SCRATCH.AIN_V3_LIVE_DEMAND (a view over AIN_V3_LIVE_COVERAGE) x AIN_V3_LIVE_PROJECT, scenario 'all supply', the same basis F2_COVERAGE_WEEK held), copied into SPD_V3_FCST below.
-- 12/16: since the v3 Snowflake cutover the AIN_V3_LIVE_* objects are tables refilled by every verified release (each holds exactly one run, the one the Outlook serves). Read-only here.
-- A forecast project belongs to a dashboard project when its v3 project id (the Airtable record id for plans) equals the dashboard project's Airtable
-- record id, or when its name (or id) equals the dashboard codename, an alternative codename or the Airtable use case name, or when the alias table
-- SPD_PLAN_ALIAS (FROM_NAME -> CODENAME; copied 12/13 from Forecast 2.0's F2_PLAN_ALIAS) links the two. Exact names only.
create or replace table SNORKEL_DB.STRATEGY.SPD_V3_FCST as
select p.attributes:kind::string kind, p.live_project_id project, p.label line_name, nullif(trim(p.pod),'') pod, d.week_start week_start_date,
       d.need_hours, d.need_experts, d.run_id, rl.released_at
from SNORKEL_DB.COWORK_SCRATCH.AIN_V3_LIVE_DEMAND d
join SNORKEL_DB.COWORK_SCRATCH.AIN_V3_LIVE_PROJECT p on p.project_id = d.project_id and p.run_id = d.run_id
left join (select run_id, max(released_at) released_at from SNORKEL_DB.COWORK_SCRATCH.AIN_V3_LIVE_RUN group by 1) rl on rl.run_id = d.run_id   -- 12/16: AIN_V3_RELEASE is retired; AIN_V3_LIVE_RUN holds the one live release
where d.scenario = 'all supply';
create or replace table SNORKEL_DB.STRATEGY.SPD_FCST_MATCH as
with s as (select kind section, project, max(line_name) name, max(pod) pod, coalesce(sum(need_hours),0) hrs
           from SNORKEL_DB.STRATEGY.SPD_V3_FCST where kind in ('plan','other') group by 1,2),
p as (select j.pkey, p.codename, max(p.rec_id) rec_id, max(p.alt_codenames) alt, max(p.use_case) use_case from SNORKEL_DB.STRATEGY.SPD_PROJ p join SNORKEL_DB.STRATEGY.MS_PD_PROJ j on j.tracker=p.codename group by 1,2),
n0 as (select p.pkey, lower(trim(f.value::string)) nm from p, lateral flatten(input => split(p.codename||coalesce(' | '||p.alt,''), ' | ')) f
       union select pkey, lower(trim(use_case)) from p),
n as (select pkey, nm from n0 where nm <> ''
      union select n0.pkey, lower(trim(a.codename)) from n0 join SNORKEL_DB.STRATEGY.SPD_PLAN_ALIAS a on lower(trim(a.from_name)) = n0.nm)
select distinct p.pkey, s.name, s.section, s.pod, s.hrs, s.project from s join p on s.project = p.rec_id
union
select distinct n.pkey, s.name, s.section, s.pod, s.hrs, s.project
from s join n on n.nm = lower(s.name) or n.nm = lower(s.project);
-- pod per project: the forecast's pod (the one with most hours) when a forecast row matches; else the Airtable "Project Pod" field; else the hand list SPD_PODS;
-- else none ("Not set" on the page).
-- 12/10 (Matt, after Nina asked why 4 projects had no pod): Airtable comes second, so the allocation team can set a pod for a project the forecast
-- does not cover yet. Airtable option names are turned into the forecast's pod names where they differ; "Coding" and "Experts" have no single forecast pod and show as written.
create or replace table SNORKEL_DB.STRATEGY.SPD_POD_NOW as
with m as (select pkey, pod, sum(hrs) hrs from SNORKEL_DB.STRATEGY.SPD_FCST_MATCH where pod is not null and pod <> '' group by 1,2 qualify row_number() over (partition by pkey order by sum(hrs) desc, pod) = 1),
a as (select j.pkey, max(case trim(t.at_pod) when 'Healthcare' then 'Health' when 'Scientific Agents (STEM)' then 'Scientific Agents' when 'OBG' then 'OBG Greenshoots'
                                         else nullif(trim(t.at_pod), '') end) pod
      from SNORKEL_DB.STRATEGY.MS_PD_PROJ j join SNORKEL_DB.STRATEGY.SPD_PROJ p on p.codename = j.tracker join SNORKEL_DB.STRATEGY.SPD_AT_PROJECTS t on t.rec_id = p.rec_id group by 1)
select j.pkey, coalesce(m.pod, a.pod, h.pod) pod, case when m.pod is not null then 'forecast' when a.pod is not null then 'Airtable' when h.pod is not null then 'hand list' end src
from (select distinct pkey from SNORKEL_DB.STRATEGY.MS_PD_PROJ) j left join m on m.pkey=j.pkey left join a on a.pkey=j.pkey left join SNORKEL_DB.STRATEGY.SPD_PODS h on h.pkey=j.pkey;
-- upcoming projects: every KIND = 'other' project of the forecast with hours that is not already a dashboard project. No sales deals (KIND = 'deal').
-- Keys stay stable because they are the summary document ids on the page: SPD_OTHER_RAMP keeps the old up_* keys and display names (matched on the name slug);
-- a project that was on the dashboard before keeps its old dashboard key (SPD_CODENAMES + SPD_KEYS); anything new gets up_<slug>.
create or replace table SNORKEL_DB.STRATEGY.SPD_UPCOMING as
with s as (select project, null::string codename, line_name name, pod, week_start_date week_of, need_hours hours, need_experts ecs
           from SNORKEL_DB.STRATEGY.SPD_V3_FCST where kind='other'),   -- 12/13: v3 has no separate codename column; keys and names still match
r as (select min(week_start_date)::string w0, max(week_start_date)::string w1, to_varchar(convert_timezone('America/Los_Angeles', max(released_at)), 'YYYY-MM-DD HH24:MI:SS') asof from SNORKEL_DB.STRATEGY.SPD_V3_FCST),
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

-- first time each project appears on the dashboard (drives the "New" marker, which the page drops after 24 hours)
create table if not exists SNORKEL_DB.STRATEGY.SPD_FIRST_SEEN (pkey string, first_seen timestamp_ltz);
insert into SNORKEL_DB.STRATEGY.SPD_FIRST_SEEN select j.pkey, current_timestamp() from SNORKEL_DB.STRATEGY.MS_PD_PROJ j where not exists (select 1 from SNORKEL_DB.STRATEGY.SPD_FIRST_SEEN f where f.pkey=j.pkey);

create or replace table SNORKEL_DB.STRATEGY.MS_PD_PIPE_F as
with j as (select pkey, tracker from SNORKEL_DB.STRATEGY.MS_PD_PROJ), w as (select wk0 from SNORKEL_DB.STRATEGY.SPD_WEEK),
cnt as (select j.pkey, c.pipeline_id, max(c.src) srcs from SNORKEL_DB.STRATEGY.SPD_COUNTED c join j on j.tracker=c.codename, w
  where (c.active_to is null or c.active_to > w.wk0) and (c.active_from is null or c.active_from < dateadd(day, 7, w.wk0)) group by 1,2),
sc as (select project_id pipeline_id, max(in_scope) in_scope, max(exclude_reason) exclude_reason from SNORKEL_DB.STRATEGY.SUPPLY_PROJECT_SCOPE group by 1),
notc as (select j.pkey, x.project_id pipeline_id, 'crosswalk' srcs, iff(sc.in_scope = false, coalesce(sc.exclude_reason, 'switched off in the supply scope table'), 'test, trial or retired queue by name, or outside its crosswalk dates') why
    from SNORKEL_DB.STRATEGY.MS_PROJ_XWALK x join j on j.tracker=x.codename left join sc on sc.pipeline_id=x.project_id
  union all select j.pkey, c.pipeline_id, 'not in the crosswalk', 'on hold: may be a test, waiting for a decision'
    from SNORKEL_DB.STRATEGY.SPD_MAP_CAND c join j on j.tracker=c.codename where c.action = 'map, count on hold')
select c.pkey, c.pipeline_id, pl.name, c.srcs, true included, null::string why from cnt c join SNORKEL_DB.RAW_PUBLIC_V.PIPELINE pl on pl.pipeline_id=c.pipeline_id
union all
select n.pkey, n.pipeline_id, pl.name, max(n.srcs), false, max(n.why) from notc n join SNORKEL_DB.RAW_PUBLIC_V.PIPELINE pl on pl.pipeline_id=n.pipeline_id
where not exists (select 1 from cnt c where c.pkey=n.pkey and c.pipeline_id=n.pipeline_id) group by 1,2,3;

create or replace table SNORKEL_DB.STRATEGY.MS_PD_COHORT as
select distinct p.pkey, s.pipeline_id, s.submitter_user_id user_id, s.submission_id
from SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION_VERSION v join SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION s on s.submission_id=v.submission_id
join SNORKEL_DB.STRATEGY.MS_PD_PIPE_F p on p.pipeline_id=s.pipeline_id and p.included
where v.version_source_enum='SUBMISSION' and convert_timezone('America/Los_Angeles', v.created_at)::date between (select wk0 from SNORKEL_DB.STRATEGY.SPD_WEEK) and (select wk0 + 6 from SNORKEL_DB.STRATEGY.SPD_WEEK) and v.created_at >= (select dateadd(day, -1, wk0) from SNORKEL_DB.STRATEGY.SPD_WEEK) and v.created_at < (select dateadd(day, 9, wk0) from SNORKEL_DB.STRATEGY.SPD_WEEK)
  and not coalesce(v._fivetran_deleted,false) and not coalesce(s._fivetran_deleted,false);

create or replace table SNORKEL_DB.STRATEGY.MS_PD_DP as
select distinct p.pkey, r.submission_id from SNORKEL_DB.RAW_PUBLIC_V.REVIEW r join SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION s on s.submission_id=r.submission_id
join SNORKEL_DB.STRATEGY.MS_PD_PIPE_F p on p.pipeline_id=s.pipeline_id and p.included and p.pkey<>'shasta'
where r.review_result_enum='ACCEPT' and convert_timezone('America/Los_Angeles', r.created_at)::date between (select wk0 from SNORKEL_DB.STRATEGY.SPD_WEEK) and (select wk0 + 6 from SNORKEL_DB.STRATEGY.SPD_WEEK) and r.created_at >= (select dateadd(day, -1, wk0) from SNORKEL_DB.STRATEGY.SPD_WEEK) and r.created_at < (select dateadd(day, 9, wk0) from SNORKEL_DB.STRATEGY.SPD_WEEK) and not coalesce(r._fivetran_deleted,false)
  and not exists (select 1 from SNORKEL_DB.RAW_PUBLIC_V.REVIEW r2 where r2.submission_id=r.submission_id and r2.created_at>r.created_at and r2.review_result_enum in ('REJECT','NEEDS_REVISION') and not coalesce(r2._fivetran_deleted,false))
union
select distinct 'shasta', w.submission_id from SNORKEL_DB.STRATEGY.MS_T7_DPSUBS_W w where w.codename='Shasta' and w.basis='STATE' and convert_timezone('America/Los_Angeles', w.accepted_at)::date between (select wk0 from SNORKEL_DB.STRATEGY.SPD_WEEK) and (select wk0 + 6 from SNORKEL_DB.STRATEGY.SPD_WEEK) and w.accepted_at >= (select dateadd(day, -1, wk0) from SNORKEL_DB.STRATEGY.SPD_WEEK) and w.accepted_at < (select dateadd(day, 9, wk0) from SNORKEL_DB.STRATEGY.SPD_WEEK);

-- 12/2: the same two tables for the trailing 7 days (page toggle).
create or replace table SNORKEL_DB.STRATEGY.MS_PD_COHORT_T7 as
select distinct p.pkey, s.pipeline_id, s.submitter_user_id user_id, s.submission_id
from SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION_VERSION v join SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION s on s.submission_id=v.submission_id
join SNORKEL_DB.STRATEGY.MS_PD_PIPE_F p on p.pipeline_id=s.pipeline_id and p.included
where v.version_source_enum='SUBMISSION' and convert_timezone('America/Los_Angeles', v.created_at)::date between (select t7_from from SNORKEL_DB.STRATEGY.SPD_WEEK) and (select t7_to from SNORKEL_DB.STRATEGY.SPD_WEEK) and v.created_at >= (select dateadd(day, -1, t7_from) from SNORKEL_DB.STRATEGY.SPD_WEEK) and v.created_at < (select dateadd(day, 2, t7_to) from SNORKEL_DB.STRATEGY.SPD_WEEK)
  and not coalesce(v._fivetran_deleted,false) and not coalesce(s._fivetran_deleted,false);

create or replace table SNORKEL_DB.STRATEGY.MS_PD_DP_T7 as
select distinct p.pkey, r.submission_id from SNORKEL_DB.RAW_PUBLIC_V.REVIEW r join SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION s on s.submission_id=r.submission_id
join SNORKEL_DB.STRATEGY.MS_PD_PIPE_F p on p.pipeline_id=s.pipeline_id and p.included and p.pkey<>'shasta'
where r.review_result_enum='ACCEPT' and convert_timezone('America/Los_Angeles', r.created_at)::date between (select t7_from from SNORKEL_DB.STRATEGY.SPD_WEEK) and (select t7_to from SNORKEL_DB.STRATEGY.SPD_WEEK) and r.created_at >= (select dateadd(day, -1, t7_from) from SNORKEL_DB.STRATEGY.SPD_WEEK) and r.created_at < (select dateadd(day, 2, t7_to) from SNORKEL_DB.STRATEGY.SPD_WEEK) and not coalesce(r._fivetran_deleted,false)
  and not exists (select 1 from SNORKEL_DB.RAW_PUBLIC_V.REVIEW r2 where r2.submission_id=r.submission_id and r2.created_at>r.created_at and r2.review_result_enum in ('REJECT','NEEDS_REVISION') and not coalesce(r2._fivetran_deleted,false))
union
select distinct 'shasta', w.submission_id from SNORKEL_DB.STRATEGY.MS_T7_DPSUBS_W w where w.codename='Shasta' and w.basis='STATE' and convert_timezone('America/Los_Angeles', w.accepted_at)::date between (select t7_from from SNORKEL_DB.STRATEGY.SPD_WEEK) and (select t7_to from SNORKEL_DB.STRATEGY.SPD_WEEK) and w.accepted_at >= (select dateadd(day, -1, t7_from) from SNORKEL_DB.STRATEGY.SPD_WEEK) and w.accepted_at < (select dateadd(day, 2, t7_to) from SNORKEL_DB.STRATEGY.SPD_WEEK);

-- Domain classifier: only submissions that have no label yet go to the AI.
create or replace table SNORKEL_DB.STRATEGY.MS_PD_AI_IN as
with scope as (select * from (select pkey, submission_id from (select pkey, submission_id from SNORKEL_DB.STRATEGY.MS_PD_COHORT union select pkey, submission_id from SNORKEL_DB.STRATEGY.MS_PD_DP union select pkey, submission_id from SNORKEL_DB.STRATEGY.MS_PD_COHORT_T7 union select pkey, submission_id from SNORKEL_DB.STRATEGY.MS_PD_DP_T7) u where pkey in (select pkey from SNORKEL_DB.STRATEGY.MS_PD_CATS)) z where not exists (select 1 from SNORKEL_DB.STRATEGY.MS_PD_LAB l where l.submission_id=z.submission_id)),
-- 12/16: read every version of the submission (SUBMISSION, EVALUATION, REVIEW), newest value per field, and put the file name and the
-- review report / quality-check text first, with automated lint last. Before this, only one SUBMISSION version was read, and for Gerbil it
-- held only rubric lint and static checks, so 70% of Gerbil submissions came back "None of these".
v as (select s.pkey, s.submission_id, sv.created_at, sv.data from scope s join SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION_VERSION sv on sv.submission_id=s.submission_id where not coalesce(sv._fivetran_deleted,false)),
leaves0 as (select v.submission_id, v.created_at, f.path, f.value::string val from v, lateral flatten(input=>v.data, recursive=>true) f
  where typeof(f.value)='VARCHAR' and length(f.value::string)>=12 and not regexp_like(f.value::string,'^[0-9a-f]{8}-[0-9a-f]{4}-.*') and f.value::string not ilike 'http%' and f.path not ilike '%feedback%' and f.path not ilike '%sharpen_text%'),
leaves as (select submission_id, path, val from leaves0 qualify row_number() over (partition by submission_id, path order by created_at desc)=1),
ranked as (select submission_id, path, regexp_replace(path,'[0-9a-f]{8}-[0-9a-f-]{27}','') p2,
  case when path ilike '%.filename' and path not ilike '%metadata%' then 0
       when val like '%REVIEW REPORT%' or val like '## Quality Check Results%' then 1
       when val like 'Rubric check:%' or val like 'Reward-hack flags%' or val like 'Min-steps gate%' or val like '%GRADER ROBUSTNESS%' or path ilike '%static_checks%' or path ilike '%.notes.%' or path ilike '%.metadata.%' then 3 else 2 end pr,
  case when val like '%REVIEW REPORT%' or val like '## Quality Check Results%' then left(regexp_replace(val,'[=\\-]{5,}',''),1500) else left(val,400) end v2 from leaves),
txt as (select submission_id, left(listagg(p2||': '||v2, '\n') within group (order by pr, path), 6000) content from ranked group by 1),
tags as (select sb.submission_id, listagg(distinct tt.tag, ', ') tags from scope s join SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION sb on sb.submission_id=s.submission_id join SNORKEL_DB.RAW_PUBLIC_V.TASK_TAG tt on tt.task_id=sb.input_task_id and tt.tag_type_enum='REQUIRED' and not coalesce(tt._fivetran_deleted,false) group by 1)
select s.pkey, s.submission_id, 'Work queue: '||coalesce(p.name,'')||'\nTask tags: '||coalesce(tags.tags,'none')||'\nContent:\n'||coalesce(txt.content,'') txt
from scope s join SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION sb on sb.submission_id=s.submission_id left join SNORKEL_DB.RAW_PUBLIC_V.PIPELINE p on p.pipeline_id=sb.pipeline_id left join txt on txt.submission_id=s.submission_id left join tags on tags.submission_id=s.submission_id;
create or replace table SNORKEL_DB.STRATEGY.MS_PD_AI_OUT as
select i.pkey, i.submission_id, AI_CLASSIFY(i.txt, c.cats, {'task_description':'The text describes one piece of work an expert submitted on a data-labelling project: the name of the work queue, any tags on the task, and the content. Pick the one professional domain the work is about, using the description of a domain where one is given. Pick "None of these" only if no category fits.'}):labels[0]::string lab
from SNORKEL_DB.STRATEGY.MS_PD_AI_IN i join SNORKEL_DB.STRATEGY.MS_PD_CATS c on c.pkey=i.pkey;
create or replace table SNORKEL_DB.STRATEGY.MS_PD_AI_RETRY as
with plain as (select c.pkey, array_agg(f.value:label::string) cats from SNORKEL_DB.STRATEGY.MS_PD_CATS c, lateral flatten(input=>c.cats) f group by 1)
select i.pkey, i.submission_id, AI_CLASSIFY(left(i.txt, 3500), p.cats, {'task_description':'Pick the one academic or professional field this piece of expert work is about. If it is written in or about a listed language, pick that language.'}):labels[0]::string lab
from SNORKEL_DB.STRATEGY.MS_PD_AI_IN i join plain p on p.pkey=i.pkey join SNORKEL_DB.STRATEGY.MS_PD_AI_OUT o on o.submission_id=i.submission_id where o.lab is null;
insert into SNORKEL_DB.STRATEGY.MS_PD_LAB select o.pkey, o.submission_id, coalesce(o.lab, r.lab, '(no answer)') from SNORKEL_DB.STRATEGY.MS_PD_AI_OUT o left join SNORKEL_DB.STRATEGY.MS_PD_AI_RETRY r on r.submission_id=o.submission_id
where not exists (select 1 from SNORKEL_DB.STRATEGY.MS_PD_LAB l where l.submission_id=o.submission_id);

-- 12/2 (Matt): experts and datapoints by domain, for both views (wk = reporting week, t7 = trailing 7 days), projects with the AI pass only.
-- An expert with no submission placed in a real domain (AI said "None of these", gave no answer, or has not read it yet) counts once in "Activation domain unmapped".
create or replace table SNORKEL_DB.STRATEGY.MS_PD_DOMN as
with c as (select 'wk' b, pkey, user_id, submission_id from SNORKEL_DB.STRATEGY.MS_PD_COHORT union all select 't7', pkey, user_id, submission_id from SNORKEL_DB.STRATEGY.MS_PD_COHORT_T7),
d as (select 'wk' b, pkey, submission_id from SNORKEL_DB.STRATEGY.MS_PD_DP union all select 't7', pkey, submission_id from SNORKEL_DB.STRATEGY.MS_PD_DP_T7),
ok as (select submission_id, max(lab) lab from SNORKEL_DB.STRATEGY.MS_PD_LAB where lab is not null and lab not in ('None of these', '(no answer)') group by 1),
cl as (select pkey from SNORKEL_DB.STRATEGY.MS_PD_CATS),
au as (select c.b, c.pkey, c.user_id, ok.lab from c join cl on cl.pkey=c.pkey left join ok on ok.submission_id=c.submission_id),
au2 as (select b, pkey, user_id, lab from au where lab is not null
        union select b, pkey, user_id, 'Activation domain unmapped' from au group by b, pkey, user_id having count(lab) = 0),
du as (select d.b, d.pkey, d.submission_id, coalesce(ok.lab, 'Activation domain unmapped') lab from d join cl on cl.pkey=d.pkey left join ok on ok.submission_id=d.submission_id)
select b, pkey, 'a' k, lab, count(distinct user_id) n from au2 group by 1, 2, 4
union all select b, pkey, 'd', lab, count(distinct submission_id) from du group by 1, 2, 4;

create or replace table SNORKEL_DB.STRATEGY.MS_PD_EC as
with amap as (select project, pkey from SNORKEL_DB.STRATEGY.SPD_ALLOC_MAP),
al as (select m.pkey, lower(trim(a.ec_email)) email, min(a.date_alloc) alloc_dt, max(coalesce(a.origin_source,'Unknown')) src, listagg(distinct a.domain, ' | ') dom from SNORKEL_DB.STRATEGY.ALL_POST_ALLOCATION_FUNNEL a join amap m on m.project=a.project where a.ec_email is not null group by 1,2),
ro as (select p.pkey, t.user_id, min(t.created_at) role_at from SNORKEL_DB.STRATEGY.USER_TAG_HIST_V t join SNORKEL_DB.STRATEGY.MS_PD_PIPE_F p on p.pipeline_id=t.pipeline_id and p.included group by 1,2),
su as (select p.pkey, s.submitter_user_id user_id, min(v.created_at) sub_at from SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION_VERSION v join SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION s on s.submission_id=v.submission_id join SNORKEL_DB.STRATEGY.MS_PD_PIPE_F p on p.pipeline_id=s.pipeline_id and p.included where v.version_source_enum='SUBMISSION' and not coalesce(v._fivetran_deleted,false) and not coalesce(s._fivetran_deleted,false) group by 1,2),
wd as (select c.pkey, c.user_id, listagg(distinct l.lab, ' | ') sub_dom from SNORKEL_DB.STRATEGY.MS_PD_COHORT c join SNORKEL_DB.STRATEGY.MS_PD_LAB l on l.submission_id=c.submission_id group by 1,2),
us as (select coalesce(ro.pkey, su.pkey) pkey, coalesce(ro.user_id, su.user_id) user_id, ro.role_at, su.sub_at from ro full join su on su.pkey=ro.pkey and su.user_id=ro.user_id),
usr as (select us.*, lower(trim(u.email)) email, wd.sub_dom from us left join SNORKEL_DB.BASE.DIM_USER u on u.user_id=us.user_id left join wd on wd.pkey=us.pkey and wd.user_id=us.user_id),
usr1 as (select pkey, coalesce(email, user_id) pk, min(role_at) role_at, min(sub_at) sub_at, max(sub_dom) sub_dom from usr group by 1,2)
select coalesce(al.pkey, u.pkey) pkey, coalesce(al.email, u.pk) person, al.alloc_dt, al.src, al.dom alloc_dom, u.role_at, u.sub_at, u.sub_dom, (al.email is not null) in_alloc
from al full join usr1 u on u.pkey=al.pkey and u.pk=al.email;

create or replace table SNORKEL_DB.STRATEGY.MS_PD_WEEKLY as
select j.pkey, date_trunc('week', convert_timezone('America/Los_Angeles', v.created_at))::date wk, count(distinct s.submitter_user_id) active
from SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION_VERSION v join SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION s on s.submission_id=v.submission_id
join SNORKEL_DB.STRATEGY.SPD_COUNTED c on c.pipeline_id=s.pipeline_id join SNORKEL_DB.STRATEGY.MS_PD_PROJ j on j.tracker=c.codename
where v.version_source_enum='SUBMISSION' and v.created_at >= '2026-07-06' and not coalesce(v._fivetran_deleted,false) and not coalesce(s._fivetran_deleted,false)
  and (c.active_from is null or v.created_at >= c.active_from) and (c.active_to is null or v.created_at < c.active_to) group by 1,2;
insert into SNORKEL_DB.STRATEGY.SPD_RUNLOG select 'numbers', current_timestamp(), (select 'week of '||wk0::string from SNORKEL_DB.STRATEGY.SPD_WEEK)||', '||(select count(distinct user_id) from SNORKEL_DB.STRATEGY.MS_PD_COHORT)||' active experts';
