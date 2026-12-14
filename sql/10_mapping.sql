-- SPD_MAPPING_TASK. Nightly mapping chain for the Supply Project Dashboard (Matt's rules, 2026-11-25).
-- LIVE since 2026-11-25 (Matt): writes MS_PROJ_XWALK and SUPPLY_PROJECT_SCOPE. The dashboard counts only crosswalk pipelines (SPD_COUNTED).
-- It only ever deletes or re-names crosswalk rows it added itself (listed in SPD_XW_WRITES); rows added by hand or by 03 are never touched.
-- Inputs: spd/in/airtable_projects.csv (Cloud Run job) and spd/in/codename_suggestions.csv (older hand-made suggestions; the Claude task now saves to SPD_CODE_SUGGEST_IN) in the bucket; decisions in SPD_DECISIONS_SAVED (written by the page through SPD_SYNC_REQUEST).
create or replace table SNORKEL_DB.STRATEGY.SPD_AT_PROJECTS as
select $1::string rec_id, $2::string use_case, $3::string at_code, $4::string status, $5::string phase, $6::string owner, $7::string plat_id, $8::string pulled_at, $9::string at_pod   -- 12/10: Airtable "Project Pod"
from @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/in/airtable_projects.csv (file_format => 'SNORKEL_DB.STRATEGY.SPD_CSV_IN');
select 1 / iff((select count(*) from SNORKEL_DB.STRATEGY.SPD_AT_PROJECTS) between 5 and 200 and (select datediff(hour, max(pulled_at::timestamp_tz), current_timestamp()) from SNORKEL_DB.STRATEGY.SPD_AT_PROJECTS) < 26, 1, 0) airtable_list_is_fresh;

create table if not exists SNORKEL_DB.STRATEGY.SPD_DECISIONS_SAVED (decisions variant, saved_at timestamp_ltz, saved_by string);
create or replace table SNORKEL_DB.STRATEGY.SPD_DECISIONS_IN as
select f.key::string id, f.value:decision::string decision, f.value:decided_at::string decided_at
from (select decisions from SNORKEL_DB.STRATEGY.SPD_DECISIONS_SAVED qualify row_number() over (order by saved_at desc) = 1) d, lateral flatten(input => d.decisions) f;
-- Codename suggestions: the Claude Slack search task saves them through SPD_CODE_SUGGEST_SAVE; the bucket file holds older hand-made ones.
create table if not exists SNORKEL_DB.STRATEGY.SPD_CODE_SUGGEST_IN (rec_id string, suggestion string, why string, saved_at timestamp_ltz, saved_by string);
create or replace table SNORKEL_DB.STRATEGY.SPD_CODE_SUGGEST as
select rec_id, suggestion, why from SNORKEL_DB.STRATEGY.SPD_CODE_SUGGEST_IN
union all
select $1::string rec_id, $2::string suggestion, $3::string why from @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/in/codename_suggestions.csv (file_format => 'SNORKEL_DB.STRATEGY.SPD_CSV_IN')
where $1::string not in (select rec_id from SNORKEL_DB.STRATEGY.SPD_CODE_SUGGEST_IN);

-- Decisions keep what they were about (taken from the rows shown when you decided), so they survive a row disappearing later.
create table if not exists SNORKEL_DB.STRATEGY.SPD_TAB_ROWS (id string, kind string, project string, rec_id string, pipeline_id string, plat_id string, value string, item string, sub string, ecs_14d number, action string, needs boolean, why string, rationale string, run_at timestamp_ltz);
create table if not exists SNORKEL_DB.STRATEGY.SPD_XW_WRITES (pipeline_id string, codename string, written_at timestamp_ltz);
create table if not exists SNORKEL_DB.STRATEGY.SPD_DEC (id string, kind string, rec_id string, pipeline_id string, plat_id string, value string, decision string, decided_at string);
merge into SNORKEL_DB.STRATEGY.SPD_DEC d using (select i.id, i.decision, i.decided_at, r.kind, r.rec_id, r.pipeline_id, r.plat_id, r.value from SNORKEL_DB.STRATEGY.SPD_DECISIONS_IN i left join SNORKEL_DB.STRATEGY.SPD_TAB_ROWS r on r.id=i.id) s on d.id=s.id
when matched then update set decision=s.decision, decided_at=s.decided_at
when not matched and s.kind is not null then insert (id, kind, rec_id, pipeline_id, plat_id, value, decision, decided_at) values (s.id, s.kind, s.rec_id, s.pipeline_id, s.plat_id, s.value, s.decision, s.decided_at);
delete from SNORKEL_DB.STRATEGY.SPD_DEC where decision is null or decision not in ('approve','decline') or id not in (select id from SNORKEL_DB.STRATEGY.SPD_DECISIONS_IN);

-- Approved codenames join the list of record; a cleared or declined approval takes them out again.
delete from SNORKEL_DB.STRATEGY.SPD_CODENAMES where source='approved on the dashboard' and rec_id not in (select rec_id from SNORKEL_DB.STRATEGY.SPD_DEC where kind='codename' and decision='approve');
insert into SNORKEL_DB.STRATEGY.SPD_CODENAMES select d.rec_id, d.value, null, 'approved on the dashboard', current_timestamp() from SNORKEL_DB.STRATEGY.SPD_DEC d
where d.kind='codename' and d.decision='approve' and not exists (select 1 from SNORKEL_DB.STRATEGY.SPD_CODENAMES c where c.rec_id=d.rec_id);

-- NOTE: Snowflake tasks run as DAAS_STRATEGY_ADMIN alone, which cannot read CLEARWATER_SANDBOX. SPD_USE_CASE_MAP_COPY is a copy of the data team's
-- V_PROJECT_USE_CASE_MAP made by hand (sql/_copy.sql) until the data team grants that role read access.
-- Steps 1+2: projects. Codename: the crosswalk's name where there is one, else Airtable's, else the use case name.
create or replace table SNORKEL_DB.STRATEGY.SPD_PROJ as
with xa as (select codename, max(alt_codenames) alt from SNORKEL_DB.STRATEGY.MS_PROJ_XWALK group by 1)
select p.rec_id, p.use_case, p.status, p.phase, p.owner, p.at_code, coalesce(c.codename, p.at_code, p.use_case) codename, (coalesce(c.codename, p.at_code) is not null) has_code,
  nullif(array_to_string(array_distinct(array_compact(array_construct(
      iff(p.at_code is not null and lower(p.at_code) <> lower(coalesce(c.codename, p.at_code)), p.at_code, null), c.alt_name, xa.alt))), ' | '), '') alt_codenames, c.source code_source
from SNORKEL_DB.STRATEGY.SPD_AT_PROJECTS p left join SNORKEL_DB.STRATEGY.SPD_CODENAMES c on c.rec_id=p.rec_id left join xa on xa.codename=coalesce(c.codename, p.at_code);

create or replace table SNORKEL_DB.STRATEGY.SPD_PROJ_PLAT as
with a as (select distinct p.rec_id, p.use_case, p.codename, p.has_code, p.alt_codenames, t.plat_id at_plat from SNORKEL_DB.STRATEGY.SPD_PROJ p join SNORKEL_DB.STRATEGY.SPD_AT_PROJECTS t on t.rec_id=p.rec_id),
names as (select a.codename, lower(a.codename) nm from a where a.has_code union select a.codename, lower(trim(f.value::string)) from a, lateral split_to_table(coalesce(a.alt_codenames,''), '|') f where trim(f.value::string) <> ''),
sb_uc as (select use_case_name, min(engagement_id) eid, count(distinct engagement_id) n from SNORKEL_DB.STRATEGY.SPD_USE_CASE_MAP_COPY where use_case_name is not null group by 1),
nm as (select lower(name) lname, min(project_id) pid, count(*) n from SNORKEL_DB.RAW_PUBLIC_V.PROJECT where not coalesce(_fivetran_deleted,false) group by 1),
u as (select codename, at_plat plat_id, 1 ord, 'Airtable' src from a where at_plat is not null
  union all select a.codename, s.eid, 2, 'the data team''s mapping view' from a join sb_uc s on s.use_case_name=a.use_case and s.n=1
  union all select n.codename, m.pid, 3, 'its name matching the codename' from names n join nm m on m.lname=n.nm and m.n=1)
select u.codename, u.plat_id, pr.name plat_name, min_by(u.src, u.ord) plat_source from u join SNORKEL_DB.RAW_PUBLIC_V.PROJECT pr on pr.project_id=u.plat_id group by 1,2,3;

-- Step 4: every pipeline under a linked platform project.
create or replace table SNORKEL_DB.STRATEGY.SPD_MAP_CAND as
with pr as (select codename, plat_id, plat_name, plat_source from SNORKEL_DB.STRATEGY.SPD_PROJ_PLAT),
xw as (select project_id pipeline_id, max(codename) codename from SNORKEL_DB.STRATEGY.MS_PROJ_XWALK where project_id not in (select pipeline_id from SNORKEL_DB.STRATEGY.SPD_XW_WRITES) group by 1),
sc as (select project_id pipeline_id, max(in_scope) in_scope, max(exclude_reason) exclude_reason from SNORKEL_DB.STRATEGY.SUPPLY_PROJECT_SCOPE group by 1),
act as (select s.pipeline_id, count(distinct iff(v.created_at>=dateadd(day,-14,current_date()), s.submitter_user_id, null)) ecs_14d, max(v.created_at)::date last_sub
  from SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION_VERSION v join SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION s on s.submission_id=v.submission_id
  where v.version_source_enum='SUBMISSION' and not coalesce(v._fivetran_deleted,false) and not coalesce(s._fivetran_deleted,false) group by 1),
dec as (select pipeline_id, max_by(decision, decided_at) decision from SNORKEL_DB.STRATEGY.SPD_DEC where kind in ('pipeline','count') group by 1),
b as (select pr.codename, pl.pipeline_id, pl.name, pl.status, pl.type, pr.plat_name, pr.plat_source, coalesce(act.ecs_14d,0) ecs_14d, act.last_sub, xw.codename xw_code, sc.in_scope, sc.exclude_reason, dec.decision,
    (pl.name ilike any ('%assess%','%quiz%','%trial%','%test%','%proposal%','%deprecated%') and pl.name not in ('Senior_SWE_Test','Senior_SWE_Test_EC','Suite Life Production') and pl.name not ilike '[Asimov - Clinical Trials]%') flt,
    (pl.type in ('assessment','testing') or pl.name ilike any ('%calibration%','%sandbox%','%staging%','%playground%','%artifact%','%DNU%','%delete%','%do not use%','%ignore%','%(copy)%','%mock%')) odd,
    regexp_substr(pl.name, '(assess|quiz|trial|test|proposal|deprecated)', 1, 1, 'i') word
  from pr join SNORKEL_DB.RAW_PUBLIC_V.PIPELINE pl on pl.project_id=pr.plat_id and not coalesce(pl._fivetran_deleted,false)
  left join xw on xw.pipeline_id=pl.pipeline_id left join sc on sc.pipeline_id=pl.pipeline_id left join act on act.pipeline_id=pl.pipeline_id left join dec on dec.pipeline_id=pl.pipeline_id)
select codename, pipeline_id, name pipeline, status, type, plat_name, plat_source, 'platform project' found_by, ecs_14d, last_sub,
  case when xw_code = codename then 'already mapped'
       when xw_code is not null and decision = 'approve' then 'map and count'
       when xw_code is not null and decision = 'decline' then 'declined by you'
       when xw_code is not null then 'needs approval'
       when status = 'draft' then 'skipped (draft)'
       when flt then 'map, not counted'
       when in_scope = false then 'map, not counted'
       when odd and decision = 'approve' then 'map and count'
       when odd and decision = 'decline' then 'declined by you'
       when odd then 'map, count on hold'
       else 'map and count' end action,
  case when xw_code = codename then null
       when xw_code is not null then 'Already under '||xw_code||' in the crosswalk.'
       when status = 'draft' then 'Not published yet.'
       when flt then 'Name has "'||lower(word)||'": not counted.'
       when in_scope = false then 'Switched off in the supply scope table.'
       when type in ('assessment','testing') then 'Platform type is "'||type||'".'
       when name ilike '%calibration%' then 'Name says "calibration".'
       when odd then 'Name looks like a scratch queue.'
       else null end why,
  'Published under the platform project "'||plat_name||'", linked through '||plat_source||'.' rationale,
  case when xw_code is not null and xw_code <> codename then 'pipeline' when odd and not flt and status <> 'draft' and coalesce(in_scope, true) then 'count' else 'pipeline' end kind, decision
from b;

-- Step 5: projects with no platform project link. The AI finds the customer's platform project by name, then judges each of its
-- published pipelines against the use case's dataset and pod. You approve pipeline by pipeline; nothing here is mapped unseen.
create or replace table SNORKEL_DB.STRATEGY.SPD_AI_PROJ as
select p.codename label, p.codename, p.rec_id, p.use_case, p.has_code, regexp_substr(p.use_case, '^\\[([^\\]]+)\\]', 1, 1, 'e', 1) customer, d.pod
from SNORKEL_DB.STRATEGY.SPD_PROJ p left join SNORKEL_DB.STRATEGY.SPD_KEYS k on k.rec_id=p.rec_id left join SNORKEL_DB.STRATEGY.SPD_PODS d on d.pkey=k.pkey
where not exists (select 1 from SNORKEL_DB.STRATEGY.SPD_PROJ_PLAT x where x.codename = p.codename)
qualify row_number() over (partition by p.codename order by p.rec_id) = 1;
create or replace table SNORKEL_DB.STRATEGY.SPD_AI_OUT as
with names as (select distinct pr.name from SNORKEL_DB.RAW_PUBLIC_V.PROJECT pr where not coalesce(pr._fivetran_deleted,false) and pr.name is not null
    and pr.project_id not in (select plat_id from SNORKEL_DB.STRATEGY.SPD_PROJ_PLAT)
    and exists (select 1 from SNORKEL_DB.RAW_PUBLIC_V.PIPELINE pl where pl.project_id=pr.project_id and pl.status='published' and pl.created_at>=dateadd(day,-240,current_date()))),
cats as (select array_append(array_agg(object_construct('label', name)), object_construct('label','None of these','description','No platform project is named for this customer or code name')) cats from names)
select p.label, p.codename, p.rec_id, p.use_case, p.customer, p.pod, AI_CLASSIFY('Customer: '||coalesce(p.customer,'(unknown)')||'\nSalesforce use case: '||p.use_case||'\nCode name used by the supply team: '||iff(p.has_code, p.codename, '(none)'), c.cats,
 {'task_description':'Each category is the name of a project folder on a data-labelling platform. Folders are usually named for the customer or for a project code name. Pick the folder named for this customer or this code name. Pick "None of these" unless a name clearly matches.'}):labels[0]::string plat_name
from SNORKEL_DB.STRATEGY.SPD_AI_PROJ p, cats c;
create table if not exists SNORKEL_DB.STRATEGY.SPD_AI_PIPE_CACHE (rec_id string, pipeline_id string, fit string, rationale string, judged_at timestamp_ltz);
insert into SNORKEL_DB.STRATEGY.SPD_AI_PIPE_CACHE
with c as (select o.rec_id, o.use_case, o.customer, o.pod, o.plat_name, pl.pipeline_id, pl.name, left(coalesce(pl.description,''), 500) descr
  from SNORKEL_DB.STRATEGY.SPD_AI_OUT o join SNORKEL_DB.RAW_PUBLIC_V.PROJECT pr on pr.name=o.plat_name and not coalesce(pr._fivetran_deleted,false)
  join SNORKEL_DB.RAW_PUBLIC_V.PIPELINE pl on pl.project_id=pr.project_id and not coalesce(pl._fivetran_deleted,false) and pl.status='published'
  where o.plat_name is not null and o.plat_name <> 'None of these'
    and not pl.name ilike any ('%assess%','%quiz%','%trial%','%test%','%proposal%','%deprecated%')
    and pl.pipeline_id not in (select project_id from SNORKEL_DB.STRATEGY.MS_PROJ_XWALK where project_id not in (select pipeline_id from SNORKEL_DB.STRATEGY.SPD_XW_WRITES))
    and not exists (select 1 from SNORKEL_DB.STRATEGY.SPD_AI_PIPE_CACHE k where k.rec_id=o.rec_id and k.pipeline_id=pl.pipeline_id)),
j as (select c.*, AI_CLASSIFY('Use case: '||c.use_case||'\nCustomer: '||coalesce(c.customer,'(unknown)')||'\nDelivery pod: '||coalesce(c.pod,'(unknown)')||'\nWork queue name: '||c.name||'\nWork queue description: '||c.descr,
    ['Fits this use case','Does not fit'], {'task_description':'The work queue sits in the customer''s folder on a data-labelling platform. Decide whether it is delivery work for THIS use case, judging by the dataset or kind of work the use case names and by the pod. A queue for a different product of the same customer does not fit.'}):labels[0]::string fit from c)
select rec_id, pipeline_id, fit, iff(fit = 'Fits this use case', trim(SNOWFLAKE.CORTEX.COMPLETE('claude-sonnet-4-5', 'In ONE sentence of at most 20 plain words, say why this work queue fits this use case. Name the customer folder and the kind of work. No preamble, no quotation marks.\nUse case: '||use_case||'\nPod: '||coalesce(pod,'unknown')||'\nCustomer folder on the platform: '||plat_name||'\nWork queue: '||name||'\nDescription: '||descr)), null), current_timestamp()
from j;
create or replace table SNORKEL_DB.STRATEGY.SPD_AI_PIPE as
select o.rec_id, o.label project, o.plat_name, pr.project_id plat_id, pl.pipeline_id, pl.name pipeline, pl.status, k.rationale,
  (select count(distinct s.submitter_user_id) from SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION s where s.pipeline_id=pl.pipeline_id and s.created_at>=dateadd(day,-14,current_date())) ecs_14d,
  (select max(s.created_at)::date from SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION s where s.pipeline_id=pl.pipeline_id) last_sub,
  (select max_by(d.decision, d.decided_at) from SNORKEL_DB.STRATEGY.SPD_DEC d where d.kind='aipipe' and d.pipeline_id=pl.pipeline_id and d.rec_id=o.rec_id) decision
from SNORKEL_DB.STRATEGY.SPD_AI_OUT o join SNORKEL_DB.RAW_PUBLIC_V.PROJECT pr on pr.name=o.plat_name and not coalesce(pr._fivetran_deleted,false)
join SNORKEL_DB.RAW_PUBLIC_V.PIPELINE pl on pl.project_id=pr.project_id and not coalesce(pl._fivetran_deleted,false) and pl.status='published'
join SNORKEL_DB.STRATEGY.SPD_AI_PIPE_CACHE k on k.rec_id=o.rec_id and k.pipeline_id=pl.pipeline_id and k.fit='Fits this use case'
where pl.pipeline_id not in (select project_id from SNORKEL_DB.STRATEGY.MS_PROJ_XWALK where project_id not in (select pipeline_id from SNORKEL_DB.STRATEGY.SPD_XW_WRITES));
-- approved AI pipelines join the mapped set
insert into SNORKEL_DB.STRATEGY.SPD_MAP_CAND
select a.project, a.pipeline_id, a.pipeline, a.status, null, a.plat_name, 'AI match you approved', 'AI match', a.ecs_14d, a.last_sub, 'map and count', null, a.rationale, 'aipipe', a.decision
from SNORKEL_DB.STRATEGY.SPD_AI_PIPE a where a.decision='approve' and not exists (select 1 from SNORKEL_DB.STRATEGY.SPD_MAP_CAND c where c.pipeline_id=a.pipeline_id);

-- ---- WRITE the crosswalk and the supply scope.
-- Wanted = everything the rules or your approvals map: counted pipelines, plus test-named ones (mapped; the name filter keeps them uncounted).
create or replace table SNORKEL_DB.STRATEGY.SPD_XW_WANT as
select c.codename, c.pipeline_id, c.pipeline name, (c.action = 'map and count') counted, p.alt_codenames
from SNORKEL_DB.STRATEGY.SPD_MAP_CAND c left join (select codename, max(alt_codenames) alt_codenames from SNORKEL_DB.STRATEGY.SPD_PROJ group by 1) p on p.codename=c.codename
where (c.action = 'map and count' or (c.action = 'map, not counted' and c.why like 'Name has%'))
qualify row_number() over (partition by c.pipeline_id order by c.codename) = 1;
-- take back our own rows that are no longer wanted (an undo, a decline, a renamed codename, a pipeline Delivery unpublished)
create or replace table SNORKEL_DB.STRATEGY.SPD_XW_GONE as
select w.pipeline_id, w.codename from SNORKEL_DB.STRATEGY.SPD_XW_WRITES w where not exists (select 1 from SNORKEL_DB.STRATEGY.SPD_XW_WANT d where d.pipeline_id=w.pipeline_id and d.codename=w.codename);
delete from SNORKEL_DB.STRATEGY.MS_PROJ_XWALK x using SNORKEL_DB.STRATEGY.SPD_XW_GONE g where x.project_id=g.pipeline_id and x.codename=g.codename;
update SNORKEL_DB.STRATEGY.SUPPLY_PROJECT_SCOPE sc set in_scope = false, exclude_reason = 'REMOVED_ON_DASHBOARD' from SNORKEL_DB.STRATEGY.SPD_XW_GONE g
  where sc.project_id=g.pipeline_id and sc.exclude_reason = 'SYNCED_FROM_DASHBOARD' and not exists (select 1 from SNORKEL_DB.STRATEGY.SPD_XW_WANT d where d.pipeline_id=g.pipeline_id);
delete from SNORKEL_DB.STRATEGY.SPD_XW_WRITES w using SNORKEL_DB.STRATEGY.SPD_XW_GONE g where w.pipeline_id=g.pipeline_id and w.codename=g.codename;
-- add what is wanted and not yet in the crosswalk under any codename
create or replace table SNORKEL_DB.STRATEGY.SPD_XW_NEW as
select d.* from SNORKEL_DB.STRATEGY.SPD_XW_WANT d where not exists (select 1 from SNORKEL_DB.STRATEGY.MS_PROJ_XWALK x where x.project_id=d.pipeline_id);
insert into SNORKEL_DB.STRATEGY.SPD_XW_WRITES select pipeline_id, codename, current_timestamp() from SNORKEL_DB.STRATEGY.SPD_XW_NEW;
insert into SNORKEL_DB.STRATEGY.MS_PROJ_XWALK (CODENAME, PROJECT_ID, NAME, ALT_CODENAMES) select codename, pipeline_id, name, alt_codenames from SNORKEL_DB.STRATEGY.SPD_XW_NEW;
-- supply scope, same moment: one row per new pipeline (tab = codename), switched off for test-named ones; a returning pipeline is switched back on
insert into SNORKEL_DB.STRATEGY.SUPPLY_PROJECT_SCOPE (TAB, PROJECT_NAME, PROJECT_ID, ENGAGEMENT_CODEWORD, CUSTOMER_NAME, ECS_ASSIGNED, SUB_ASSIGNMENTS, EXCLUDE_REASON, IS_GATE, GATE_CANDIDATE, PCT_BEFORE_PROD, ECS_ON_BOTH, IN_SCOPE)
select n.codename, n.name, n.pipeline_id, n.codename, 'TBC', 0, 0, 'SYNCED_FROM_DASHBOARD', not n.counted, false, null, null, n.counted
from SNORKEL_DB.STRATEGY.SPD_XW_NEW n where not exists (select 1 from SNORKEL_DB.STRATEGY.SUPPLY_PROJECT_SCOPE sc where sc.project_id=n.pipeline_id);
update SNORKEL_DB.STRATEGY.SUPPLY_PROJECT_SCOPE sc set in_scope = true, exclude_reason = 'SYNCED_FROM_DASHBOARD' from SNORKEL_DB.STRATEGY.SPD_XW_NEW n
  where sc.project_id=n.pipeline_id and sc.exclude_reason = 'REMOVED_ON_DASHBOARD' and n.counted;
insert into SNORKEL_DB.STRATEGY.SPD_RUNLOG select 'crosswalk', current_timestamp(), (select count(*) from SNORKEL_DB.STRATEGY.SPD_XW_NEW)||' added, '||(select count(*) from SNORKEL_DB.STRATEGY.SPD_XW_GONE)||' taken back';

-- What the dashboard counts: the crosswalk, with the tracker's own count filter (04's MS_XW_F rule, restated here so a Sync now does not wait for
-- the tracker's 05:15 rebuild), minus anything the supply scope switches off.
create or replace table SNORKEL_DB.STRATEGY.SPD_COUNTED as
with sc as (select project_id pipeline_id, max(in_scope) in_scope from SNORKEL_DB.STRATEGY.SUPPLY_PROJECT_SCOPE group by 1)
select x.codename, x.project_id pipeline_id, iff(w.pipeline_id is not null, 'added by the dashboard job', 'crosswalk') src, k.active_from, k.active_to
from SNORKEL_DB.STRATEGY.MS_PROJ_XWALK x left join SNORKEL_DB.STRATEGY.MS_XWALK_CUTOFF k on k.project_id=x.project_id and k.codename=x.codename
left join SNORKEL_DB.STRATEGY.SPD_XW_WRITES w on w.pipeline_id=x.project_id and w.codename=x.codename left join sc on sc.pipeline_id=x.project_id
where coalesce(x.count_override, true)
  and (x.count_override = true or x.name in ('Senior_SWE_Test', 'Senior_SWE_Test_EC', 'Suite Life Production') or x.name ilike '[Asimov - Clinical Trials]%'
       or not (x.name ilike '%assess%' or x.name ilike '%quiz%' or x.name ilike '%trial%' or x.name ilike '%test%' or x.name ilike '%proposal%' or x.name ilike '%deprecated%'))
  and x.name <> 'Rudder Agreement Calibration'
  and x.name <> 'HC_Harborlight_GPV36_HPI_Note_Comparison_Calibration_HhYAL'
  and coalesce(sc.in_scope, true);

-- Rows for the approvals tab.
create or replace table SNORKEL_DB.STRATEGY.SPD_TAB_ROWS as
select iff(c.kind='count','k_','p_')||left(md5(c.pipeline_id),12) id, c.kind, c.codename project, null::string rec_id, c.pipeline_id, null::string plat_id, null::string value,
  c.pipeline item, c.status||' · '||coalesce('last work '||c.last_sub::string, 'no work yet') sub, c.ecs_14d::number ecs_14d,
  decode(c.action, 'map and count','Mapped and counted', 'map, not counted','Mapped, not counted', 'map, count on hold','Not mapped; on hold', 'needs approval','Not mapped', 'declined by you','Not mapped') action,
  (c.kind='count' or c.action in ('needs approval','declined by you')) needs, c.why, c.rationale, current_timestamp() run_at
from SNORKEL_DB.STRATEGY.SPD_MAP_CAND c where c.kind <> 'aipipe' and c.action in ('needs approval','map and count','map, not counted','map, count on hold','declined by you')
union all
select 'a_'||left(md5(a.rec_id||'|'||a.pipeline_id),12), 'aipipe', a.project, a.rec_id, a.pipeline_id, a.plat_id, a.plat_name, a.pipeline,
  a.status||' · '||coalesce('last work '||a.last_sub::string, 'no work yet'), a.ecs_14d::number, iff(a.decision='approve', 'Mapped and counted', 'Not mapped'), true,
  'AI match by customer name; no ID link.', a.rationale, current_timestamp()
from SNORKEL_DB.STRATEGY.SPD_AI_PIPE a
union all
select 'c_'||p.rec_id, 'codename', p.use_case, p.rec_id, null, null, coalesce(d.value, s.suggestion), '"'||coalesce(d.value, s.suggestion)||'"',
  iff(d.decision='approve', 'In use on the dashboard.', 'Until approved, the dashboard shows the use case name.'), null, iff(d.decision='approve', 'Codename set', 'No codename'), true,
  'No codename in Airtable.', coalesce(s.why, 'Suggested from the use case name.'), current_timestamp()
from (select rec_id, max(use_case) use_case, max(has_code::int) hc from SNORKEL_DB.STRATEGY.SPD_PROJ group by 1) p
left join SNORKEL_DB.STRATEGY.SPD_CODE_SUGGEST s on s.rec_id=p.rec_id left join SNORKEL_DB.STRATEGY.SPD_DEC d on d.rec_id=p.rec_id and d.kind='codename'
where coalesce(d.value, s.suggestion) is not null and (p.hc = 0 or d.id is not null);
insert into SNORKEL_DB.STRATEGY.SPD_RUNLOG select 'mapping', current_timestamp(), (select count(*)||' tab rows, '||count_if(needs)||' for a decision' from SNORKEL_DB.STRATEGY.SPD_TAB_ROWS);
