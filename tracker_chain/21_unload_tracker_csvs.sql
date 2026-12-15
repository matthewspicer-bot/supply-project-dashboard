-- =====================================================================================
-- Tracker refresh, step 21: UNLOAD every build input to GCS.
--
-- ⭐⭐ 2026-09-08. THIS IS WHAT REMOVES THE CREDENTIAL PROBLEM. Until now five Python steps
-- (06/13/16/19/20) opened their own Snowflake connection and PULLED these result sets to local
-- CSVs -- which is the only reason anything outside Snowflake needed Snowflake credentials, and
-- the only reason the morning run needed a browser to answer an Okta prompt. Snowflake PUSHES
-- them now, to a bucket the Cloud Run builder already reads with its own service account. No
-- key on a laptop, no ALTER USER, nothing to ask an admin for.
--
-- Reuses the EXACT SQL those five scripts ran -- extracted from them, not retyped -- so the
-- CSVs land byte-comparable and 07/14/17/18 need no change to their inputs.
--
-- ⚠ RUN AFTER chainA and chainB. Every query below reads the MS_* tables those chains build,
-- and $CMP_WK is read from MS_T7_BASIS (published by 01), not typed here.
-- ⚠ The stage and its storage integration ALREADY EXIST and are enabled -- GSHEET_MIRROR_STAGE
--   -> gcs://snorkel-supply-allocations-mirror/, via GSHEET_MIRROR_GCS_INT. Nothing new is
--   created here, which is the whole point.
-- =====================================================================================

USE WAREHOUSE BI_WH;
USE SCHEMA SNORKEL_DB.STRATEGY;
-- ⭐⭐ 2026-10-29, Matt: REPORTING DAYS ARE PACIFIC. The account default TIMEZONE is UTC, so every DATE bound
-- compared against a TIMESTAMP_TZ (the actives window, cutoffs, ::DATE casts) split days at 5 PM PT. Locus's three
-- ECs submitted the evening of 10/28 PT and landed in the NEXT window. This line runs inside the tasks' EXECUTE
-- IMMEDIATE and on the by-hand path alike; it must stay the first statement after USE in each staged file.
ALTER SESSION SET TIMEZONE = 'America/Los_Angeles';

SET CMP_WK = (SELECT CMP_WK FROM MS_T7_BASIS);

-- ⚠ EVERY UNLOAD IS **ORDER BY ALL**. Snowflake returns unload rows in whatever order the
-- warehouse produces them, and that shuffles between runs. Two consequences, both bad: a
-- byte-diff of yesterday's CSV against today's is meaningless, and any consumer that collapses
-- duplicate keys silently keeps a different row each morning. That is not hypothetical -- it is
-- exactly how the memo-row bug in 07 stayed hidden (see MEMO in 07_build_workbook.py).
-- ORDER BY ALL, not ORDER BY 1,2,3,4: several of these result sets have fewer than four columns,
-- and some carry their own ORDER BY that a positional list would collide with.
-- One format for every file: header row, quoted fields, one object per query, overwrite in place
-- so the builder never sees a half-written set or yesterday's leftovers.
-- ⚠ COMPRESSION = NONE is load-bearing. Snowflake gzips unloads by DEFAULT, so without this
-- every file lands as gzip bytes under a .csv name -- which reads as a corrupt CSV rather than
-- as a compressed one, and the builder fails on a UnicodeDecodeError 26 times over.
-- CREATE OR REPLACE, not IF NOT EXISTS: an existing format would silently keep its old settings.
CREATE OR REPLACE FILE FORMAT MS_TRACKER_CSV
  TYPE = CSV FIELD_OPTIONALLY_ENCLOSED_BY = '"' NULL_IF = () EMPTY_FIELD_AS_NULL = FALSE
  COMPRESSION = NONE;



-- ---------------------------------------------------------------- basis   (was 06_export_facts.py)
COPY INTO @GSHEET_MIRROR_STAGE/tracker/basis.csv
FROM (SELECT * FROM (select 'CUR' k, win_start d1, win_end d2 from MS_T7_WINDOW where label='CUR'
union all
select 'PREV' k, win_start, win_end from MS_T7_WINDOW where label='PREV'
union all
select 'ANCHORS' k, cmp_wk, peak_flr from MS_T7_BASIS
order by 1) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- plan   (was 06_export_facts.py)
COPY INTO @GSHEET_MIRROR_STAGE/tracker/plan.csv
FROM (SELECT * FROM (select d.codename, d.plan_domain, d.need_wk, d.sort_ord,
       dp.dp_wk, p.peak_wk::string peak_wk, p.need_peak
from MS_PLAN_DOMAINS_T7 d
left join MS_PLAN_DP_T7   dp on dp.codename=d.codename and dp.plan_domain=d.plan_domain
left join MS_PLAN_PEAK_T7 p  on p.codename=d.codename  and p.plan_domain=d.plan_domain
order by d.codename, d.sort_ord) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- actives   (was 06_export_facts.py)
COPY INTO @GSHEET_MIRROR_STAGE/tracker/actives.csv
FROM (SELECT * FROM (with grid as (
  select d.codename, d.plan_domain, m.method, w.label win
  from MS_PLAN_DOMAINS_T7 d
  -- ⚠ MUST STAY IDENTICAL TO THE GRID IN Q["actives"] IN 06_export_facts.py. This list IS the
  -- grid, so a method missing here exports NO ROWS and its column reads blank rather than n/a --
  -- and any project whose MS_CHOSEN_METHOD points at the missing method reads NO ACTIVES AT ALL.
  -- G_TASKCAT (Terminus-only) was added to 06 on 2026-09-15 and missed here, so the 09-16 12:07
  -- nightly published Terminus 3.0 with blank actives against 661 real submitters. Adding a
  -- method means editing BOTH files, then stage_sql.sh.
  cross join (select 'A_ALLOC' method union all select 'B_TASKTAG' union all select 'C_FORM'
              union all select 'D_PIPELINE' union all select 'E_SKILL' union all select 'F_USERTAG'
              union all select 'G_TASKCAT') m
  cross join MS_T7_WINDOW w
),
agg as (
  select win, codename, plan_domain, method, count(distinct user_id) ecs
  from MS_T7_RESOLVED_ALL_W group by all
)
select g.win, g.codename, g.plan_domain, g.method, coalesce(a.ecs,0) ecs
from grid g left join agg a
  on a.win=g.win and a.codename=g.codename and a.plan_domain=g.plan_domain and a.method=g.method
order by g.codename, g.plan_domain, g.method) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- dp   (was 06_export_facts.py)
COPY INTO @GSHEET_MIRROR_STAGE/tracker/dp.csv
FROM (SELECT * FROM (with grid as (
  select d.codename, d.plan_domain, b.basis, w.label win
  from MS_PLAN_DOMAINS_T7 d
  cross join (select 'REVIEW' basis union all select 'PACKAGED' union all select 'DELIVERED'
              union all select 'STATE' union all select 'WORKFLOW_A') b   -- WORKFLOW_A: Otter, 05 (2026-10-19)
  cross join MS_T7_WINDOW w
)
select g.win, g.codename, g.plan_domain, g.basis, coalesce(s.dps,0) dps
from grid g
left join MS_T7_DPSTAT s
  on s.win=g.win and s.codename=g.codename and s.plan_domain=g.plan_domain and s.basis=g.basis
order by g.codename, g.plan_domain, g.basis) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- chosen   (was 06_export_facts.py)
COPY INTO @GSHEET_MIRROR_STAGE/tracker/chosen.csv
FROM (SELECT * FROM (select cm.codename,
       iff(cm.method='E_SKILLTAG','E_SKILL',cm.method) act_method,
       b.basis dp_basis
from MS_CHOSEN_METHOD cm
left join MS_T7_DPBASIS b on b.codename=cm.codename
order by cm.codename) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- memo   (was 06_export_facts.py)
COPY INTO @GSHEET_MIRROR_STAGE/tracker/memo.csv
FROM (SELECT * FROM (select 'ACT' kind, c.win, c.codename, cm.method basis,
       count(distinct c.user_id) n_distinct,
       count(distinct case when r.user_id is null then c.user_id end) n_no_domain
from MS_T7_COHORT_W c
join MS_CHOSEN_METHOD cm on cm.codename=c.codename
left join MS_T7_RESOLVED_W r
       on r.win=c.win and r.codename=c.codename and r.user_id=c.user_id
group by all
union all
select 'DP', m.win, m.codename, m.basis, m.dps_distinct,
       m.dps_distinct - coalesce((select count(distinct s2.submission_id)
                                  from MS_T7_DPSUBS_W s2
                                  join MS_T7_DPRESOLVED_W r2
                                    on r2.win=s2.win and r2.codename=s2.codename
                                   and r2.submission_id=s2.submission_id
                                  where s2.win=m.win and s2.codename=m.codename
                                    and s2.basis=m.basis),0)
from MS_T7_DPMEMO m) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- ramp   (was 06_export_facts.py)
-- ⭐⭐ 2026-09-11: MUST STAY IDENTICAL TO Q["ramp"] IN 06_export_facts.py. Reading only
-- MS_PLAN_LONG_T7 left nine projects with no ramp plan link on the tab (Rudder, whose plan is
-- PROJECT-LEVEL ONLY, and the seven expired plans) -- all of them have a workbook in the
-- mirror. Part B picks up any tracked project that view yields no row for. See 06 for the full
-- reasoning; DOMAINS = 0 is the signal for project-level-only and 07 renders it as such.
COPY INTO @GSHEET_MIRROR_STAGE/tracker/ramp.csv
FROM (SELECT * FROM (
with a as (
  select codename, any_value(sheet_id) sheet_id,
         max(sheet_modified_time)::string sheet_modified,
         min(cur_wk)::string cur_wk, min(week_alignment) week_alignment,
         count(distinct plan_domain) domains,
         max(iff(negative_flag,1,0)) has_negative,
         max(iff(source_row_count>1,1,0)) had_dup_week
  from MS_PLAN_LONG_T7 where in_tracker group by codename
),
latest as (
  select x.codename, v.sheet_id,
         row_number() over (partition by x.codename
                            order by max(v.sheet_modified_time) desc) rn
  from MS_RAMP_PLANS_V v
  join MS_RAMP_XW x on x.ext = trim(v.external_project_name) and x.in_tracker
  where not exists (select 1 from a where a.codename = x.codename)
  group by x.codename, v.sheet_id
),
b as (
  select l.codename, any_value(v.sheet_id) sheet_id,
         max(v.sheet_modified_time)::string sheet_modified,
         null::string cur_wk, min(v.week_alignment) week_alignment,
         count(distinct case when v.level not ilike 'Project_Level' then v.level end) domains,
         max(iff(v.qty < 0,1,0)) has_negative,
         max(iff(v.source_row_count > 1,1,0)) had_dup_week
  from latest l
  join MS_RAMP_PLANS_V v on v.sheet_id = l.sheet_id
  where l.rn = 1
  group by l.codename
)
select codename, sheet_id, sheet_modified, cur_wk, week_alignment,
       domains, has_negative, had_dup_week from a
union all
select codename, sheet_id, sheet_modified, cur_wk, week_alignment,
       domains, has_negative, had_dup_week from b
order by codename) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- expired   (was 06_export_facts.py)
COPY INTO @GSHEET_MIRROR_STAGE/tracker/expired.csv
FROM (SELECT * FROM (select codename, last_wk::string last_wk, n_domains from MS_PLAN_EXPIRED order by codename) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- pending   (was 06_export_facts.py)
COPY INTO @GSHEET_MIRROR_STAGE/tracker/pending.csv
FROM (SELECT * FROM (select codename, first_domain_wk::string first_domain_wk, last_wk::string last_wk, n_domains
from MS_PLAN_PENDING order by codename) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- alloc   (was 06_export_facts.py)
COPY INTO @GSHEET_MIRROR_STAGE/tracker/alloc.csv
FROM (SELECT * FROM (select codename, plan_domain,
       b2_activation_expected b2, a2_no_further a2, pace_per_week
from MS_ALLOC_PIPE where as_of = (select max(as_of) from MS_ALLOC_PIPE)
order by codename, plan_domain) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- avail   (was 06_export_facts.py)
COPY INTO @GSHEET_MIRROR_STAGE/tracker/avail.csv
FROM (SELECT * FROM (select codename, method, count(*) n_label_mappings
from MS_T7_LABELMAP group by all order by codename, method) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- curves   (was 06_export_facts.py)
COPY INTO @GSHEET_MIRROR_STAGE/tracker/curves.csv
FROM (SELECT * FROM (select 'RET' kind, codename, k, p_k val, src, n_k from MS_RATE_RET_V
union all
select 'ACT', codename, k, c_k, src, n_k from MS_RATE_ACT_V
order by kind, codename, k) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- rates   (was 06_export_facts.py)
COPY INTO @GSHEET_MIRROR_STAGE/tracker/rates.csv
FROM (SELECT * FROM (select coalesce(b.codename, r.codename)       codename,
       coalesce(b.plan_domain, r.plan_domain) plan_domain,
       r.wks, b.n_actives, b.b1, b.ret_src, b.ret_n1,
       r.n_pool, r.c2_actrate, r.d2_retrate, r.b3_actrate, r.c3_retrate,
       r.act_src, r.act_n1, r.zero_act, r.off_platform
from MS_RATE_234 r
full outer join MS_RATE_1B b
  on b.codename = r.codename and b.plan_domain = r.plan_domain
where coalesce(b.codename, r.codename) is not null
order by 1, 2) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- s2   (was 06_export_facts.py)
COPY INTO @GSHEET_MIRROR_STAGE/tracker/s2.csv
FROM (SELECT * FROM (select codename, plan_domain, wks,
       a2_alloc_30d, n_activated, b2_act_to_date, c2_incr_act, d2_retrate,
       act_src, act_n1, zero_act, off_platform
from MS_S2_RATES
order by codename, plan_domain) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- s2ref   (was 06_export_facts.py)
COPY INTO @GSHEET_MIRROR_STAGE/tracker/s2ref.csv
FROM (SELECT * FROM (select codename, plan_domain, ref_total_alloc, ref_ever_active, ref_act_rate
from MS_S2_DOMREF order by codename, plan_domain) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- s2unmapped   (was 06_export_facts.py)
COPY INTO @GSHEET_MIRROR_STAGE/tracker/s2unmapped.csv
FROM (SELECT * FROM (select codename, alloc_any_label, alloc_on_a_domain, alloc_unmapped
from MS_S2_UNMAPPED where alloc_unmapped > 0 order by alloc_unmapped desc) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- recruiter_offers   (was 13_recruiting_bpo_export.py)
COPY INTO @GSHEET_MIRROR_STAGE/tracker/recruiter_offers.csv
FROM (SELECT * FROM (select coalesce(nullif(trim(recruiter),''), '(no recruiter)') recruiter,
       recruiter_initials,
       first_added_date,
       coalesce(nullif(trim(topic),''), '(no topic)')  topic,
       level_0, level_1,
       count(*) offers
from RECRUITING_SHEET_MIRROR
where first_added_date is not null
  and first_added_date >= dateadd('day', -180, $CMP_WK)
  and first_added_date <= $CMP_WK
group by all
order by recruiter, first_added_date) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- bpo_identified   (was 13_recruiting_bpo_export.py)
COPY INTO @GSHEET_MIRROR_STAGE/tracker/bpo_identified.csv
FROM (SELECT * FROM (-- ⚠ Do NOT name a CTE `asof` here. ASOF is a Snowflake reserved word (ASOF JOIN), so
-- `from ALL_POST_ALLOCATION_FUNNEL, asof` parses as the start of a join clause and the whole
-- query dies with "unexpected 'where'" pointing at the NEXT line -- which sends you looking in
-- the wrong place entirely. A scalar subquery needs no name and reads better anyway.
with alloc as (
  select distinct lower(ec_email) ec_email
  from ALL_POST_ALLOCATION_FUNNEL
  where date_alloc is not null
    and date_alloc <= (select dateadd('day', -1, win_end)
                       from MS_T7_WINDOW where label = 'CUR')
    and not coalesce(is_duplicate_email, false)
)
select b.bpo_name,
       coalesce(nullif(trim(b.project_raw),''), '(not stated)') project_raw,
       coalesce(nullif(trim(b.domain_raw),''),  '(not stated)') domain_raw,
       lower(b.ec_email) ec_email,
       to_varchar(b.submission_ts) ident_ts_text,
       iff(a.ec_email is null, 0, 1) is_allocated,
       b.extract_status
from BPO_IDENTIFIED_ECS b
left join alloc a on a.ec_email = lower(b.ec_email)
where b.ec_email is not null) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- bpo_active   (was 13_recruiting_bpo_export.py)
COPY INTO @GSHEET_MIRROR_STAGE/tracker/bpo_active.csv
FROM (SELECT * FROM (with bpo as (
  select distinct lower(ec_email) ec_email, bpo_name from BPO_IDENTIFIED_ECS
  where ec_email is not null
),
u as (select lower(email) email, min(user_id) user_id
      from SNORKEL_DB.STRATEGY.PLATFORM_USER_V where email is not null group by 1),
act as (
  -- active = submitted in the 30 days to the basis date. MS_RATE_ECWEEK is week-grain,
  -- so this is "any week starting on or after 07-15", i.e. slightly generous at the edge.
  select distinct codename, user_id from MS_RATE_ECWEEK
  where wk >= dateadd('day', -30, $CMP_WK)
)
select b.bpo_name,
       r.codename,
       r.plan_domain,
       count(distinct b.ec_email) ecs_active
from bpo b
join u  on u.email = b.ec_email
join act a on a.user_id = u.user_id
join (select distinct codename, plan_domain, lower(ec_email) ec_email
      from MS_ALLOC_RESOLVED where plan_domain is not null) r
  on r.ec_email = b.ec_email and r.codename = a.codename
group by all
order by ecs_active desc) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- bpo_allocated   (was 13_recruiting_bpo_export.py)
COPY INTO @GSHEET_MIRROR_STAGE/tracker/bpo_allocated.csv
FROM (SELECT * FROM (with bpo as (select distinct lower(ec_email) ec_email, bpo_name from BPO_IDENTIFIED_ECS
             where ec_email is not null)
select b.bpo_name, r.codename, r.plan_domain, count(distinct b.ec_email) ecs_allocated
from bpo b
join (select distinct codename, plan_domain, lower(ec_email) ec_email
      from MS_ALLOC_RESOLVED where plan_domain is not null) r on r.ec_email = b.ec_email
group by all) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- bpo_loaded   (was 13_recruiting_bpo_export.py)
COPY INTO @GSHEET_MIRROR_STAGE/tracker/bpo_loaded.csv
FROM (SELECT * FROM (select max(loaded_at)::string max_loaded_at, count(*) n from BPO_IDENTIFIED_ECS) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- fetcher   (was 16_sequoia_levers_export.py)
COPY INTO @GSHEET_MIRROR_STAGE/tracker/fetcher.csv
FROM (SELECT * FROM (with u as (select lower(email) email, min(user_id) user_id from SNORKEL_DB.STRATEGY.PLATFORM_USER_V
           where email is not null group by 1),
act as (select distinct user_id from MS_RATE_ECWEEK),
al as (select distinct lower(ec_email) ec_email, project from ALL_POST_ALLOCATION_FUNNEL
       where date_alloc is not null and not coalesce(is_duplicate_email,false))
select coalesce(nullif(trim(f.PROJECT),''),'(not stated)') requested_project,
       coalesce(nullif(trim(f.DOMAIN),''),'(not stated)') domain_raw,
       lower(f.EMAIL) ec_email,
       coalesce(f.STATUS,'(blank)') status,
       iff(al.ec_email is not null,1,0) allocated_any,
       iff(al.project = 'Sequoia',1,0) allocated_sequoia,
       iff(a.user_id is not null,1,0) ever_active
from FETCHER_ECS_MIRROR f
left join u on u.email = lower(f.EMAIL)
left join act a on a.user_id = u.user_id
left join al on al.ec_email = lower(f.EMAIL)
where not coalesce(f.IS_OFFBOARDED,false) and f.EMAIL is not null) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- qualified   (was 16_sequoia_levers_export.py)
COPY INTO @GSHEET_MIRROR_STAGE/tracker/qualified.csv
FROM (SELECT * FROM (with u as (select lower(email) email, min(user_id) user_id from SNORKEL_DB.STRATEGY.PLATFORM_USER_V
           where email is not null group by 1),
act as (select distinct user_id from MS_RATE_ECWEEK),
q as (
  select distinct lower(p.EC_EMAIL) ec,
         coalesce(nullif(trim(p.DOMAIN),''),'(blank)') domain
  from P0_POST_ALLOCATION_FUNNEL p
  left join u on u.email = lower(p.EC_EMAIL)
  left join act a on a.user_id = u.user_id
  where p.PROJECT = 'Sequoia'
    and coalesce(p.PROJECT_TEAM_FEEDBACK,'') <> 'Does not meet qualifications'
    and not coalesce(p.IS_DUPLICATE_EMAIL,false)
    and a.user_id is null          -- never activated
),
-- ⚠ THE OVERLAP THAT MAKES THIS LEVER DOUBLE-COUNT IF IGNORED. Qualified ECs are already
-- ALLOCATED, so any of them allocated within the last 30 days is already priced into 2a/2c/2e
-- on Forecasted at Peak. On Biology that is 52 of 107. Only the rest is a new lever.
recent as (
  select distinct lower(ec_email) ec from MS_ALLOC_ACT
  where codename = 'Sequoia'
    and date_alloc >= dateadd('day',-30,$CMP_WK)
    and date_alloc <= $CMP_WK
)
select q.domain,
       count(*) qualified_never_active,
       count(distinct iff(r.ec is not null, q.ec, null)) in_30d_cohort,
       count(distinct iff(r.ec is null, q.ec, null))     net_new
from q left join recent r on r.ec = q.ec
group by 1 order by 2 desc) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- rec_channel_rate   (was 16_sequoia_levers_export.py)
COPY INTO @GSHEET_MIRROR_STAGE/tracker/rec_channel_rate.csv
FROM (SELECT * FROM (with u as (select lower(email) email, min(user_id) user_id from SNORKEL_DB.STRATEGY.PLATFORM_USER_V
           where email is not null group by 1),
act as (select distinct user_id, codename from MS_RATE_ECWEEK),
f as (
  select a.PROJECT, coalesce(nullif(trim(a.DOMAIN),''),'(blank)') DOMAIN,
         lower(a.EC_EMAIL) EC_EMAIL, a.DATE_ALLOC, a.ORIGIN_SOURCE_ALT
  from ALL_POST_ALLOCATION_FUNNEL a
  where a.ORIGIN_SOURCE_ALT = 'Snorkel Recruiter'
    and a.DATE_ALLOC is not null
    and a.DATE_ALLOC <= dateadd('week',-3,$CMP_WK)
    and not coalesce(a.IS_DUPLICATE_EMAIL,false)
)
select f.PROJECT, f.DOMAIN,
       count(distinct f.EC_EMAIL) allocated,
       count(distinct iff(ac.user_id is not null, f.EC_EMAIL, null)) activated
from f
left join u on u.email = f.EC_EMAIL
left join act ac on ac.user_id = u.user_id and ac.codename = f.PROJECT
group by 1,2 order by allocated desc) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- offer_to_active   (was 19_offer_to_active_export.py)
COPY INTO @GSHEET_MIRROR_STAGE/tracker/offer_to_active.csv
FROM (SELECT * FROM (with off as (
  -- one row per EC x topic, on offers old enough to have converted
  select lower(EC_EMAIL) ec, trim(TOPIC) topic, min(FIRST_ADDED_DATE) d
  from RECRUITING_SHEET_MIRROR
  where FIRST_ADDED_DATE is not null
    and FIRST_ADDED_DATE <= dateadd('week',-3,$CMP_WK)
    and FIRST_ADDED_DATE >= dateadd('day',-120,$CMP_WK)
    and nullif(trim(TOPIC),'') is not null
  group by 1,2
),
u as (select lower(email) email, min(user_id) user_id from SNORKEL_DB.STRATEGY.PLATFORM_USER_V
      where email is not null group by 1),
act as (select distinct user_id, codename from MS_RATE_ECWEEK),
al as (
  select distinct lower(EC_EMAIL) ec, PROJECT,
         coalesce(nullif(trim(DOMAIN),''),'(blank)') domain
  from ALL_POST_ALLOCATION_FUNNEL
  where DATE_ALLOC is not null and not coalesce(IS_DUPLICATE_EMAIL,false)
    -- ⚠ THE SAME TWO EXCLUSIONS MS_ALLOC_XW ALREADY DOCUMENTS, and skipping them here was a
    -- real bug. 'Sequoia Screened' is the CREDENTIAL-SCREENING pool: 3,782 rows, every one
    -- never-submitted, and its DOMAIN column holds free-text screening verdicts rather than
    -- domain labels. Because project attribution downstream matched on the first token of the
    -- project name, it folded into 'Sequoia' and dragged in offers with zero activations --
    -- Sequoia Biology read 6/310 instead of 6/258, and Mathematics carried 95 screened rows
    -- with no activations at all.
    -- 'Insurance Underwriting' is 39 rows, latest 03-16, predating Olympus's current ramp.
    and PROJECT not in ('Sequoia Screened', 'Insurance Underwriting')
),
den as (select topic, count(distinct ec) offered from off group by 1)
select o.topic, d.offered,
       a.PROJECT, a.domain,
       count(distinct o.ec) allocated_here,
       count(distinct iff(ac.user_id is not null, o.ec, null)) active_here
from off o
join den d on d.topic = o.topic
join al a on a.ec = o.ec
left join u on u.email = o.ec
left join act ac on ac.user_id = u.user_id and ac.codename = a.PROJECT
group by 1,2,3,4
having count(distinct o.ec) >= 3
order by active_here desc) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- bpo_ec_active   (was 20_bpo_ec_active_export.py)
COPY INTO @GSHEET_MIRROR_STAGE/tracker/bpo_ec_active.csv
FROM (SELECT * FROM (WITH b AS (SELECT DISTINCT LOWER(EC_EMAIL) EC_EMAIL FROM BPO_IDENTIFIED_ECS
           WHERE EC_EMAIL IS NOT NULL),
u AS (SELECT LOWER(EMAIL) EMAIL, MIN(USER_ID) USER_ID FROM SNORKEL_DB.STRATEGY.PLATFORM_USER_V
      WHERE EMAIL IS NOT NULL GROUP BY 1),
a AS (SELECT DISTINCT USER_ID FROM MS_RATE_ECWEEK)
SELECT b.EC_EMAIL, IFF(a.USER_ID IS NOT NULL, 1, 0) EVER_ACTIVE
FROM b LEFT JOIN u ON u.EMAIL = b.EC_EMAIL LEFT JOIN a ON a.USER_ID = u.USER_ID) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- asimov_deepdive   (was 23_asimov_deepdive.sql)
COPY INTO @GSHEET_MIRROR_STAGE/tracker/asimov_deepdive.csv
FROM (SELECT * FROM (SELECT * FROM MS_ASIMOV_DEEPDIVE) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- cadence   (was 06_export_facts.py)
-- ⭐ 2026-09-11. Both of the unloads below are NEW INPUTS TO 07 and they exist here as well as
-- in 06 for one reason: 06 runs only on the by-hand path, and the nightly container gets its
-- CSVs from this file. A fact added to 06 alone is a caveat that appears when Matt runs the
-- refresh and silently vanishes at 06:15 -- the same tab, the same day, two different readings.
-- 07 tolerates either file being absent (it degrades to no caveat rather than crashing), which
-- is what makes THIS the failure that would never have announced itself.
COPY INTO @GSHEET_MIRROR_STAGE/tracker/cadence.csv
FROM (SELECT * FROM (select codename, plan_domain, step_days, n_weeks,
       plan_wk_used::string plan_wk_used, last_wk::string last_wk
from MS_PLAN_CADENCE order by codename) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- plansrc   (was 06_export_facts.py)
-- ⚠ MUST STAY IDENTICAL TO Q["plansrc"] IN 06_export_facts.py -- same 9 columns, same order.
-- Built in 01 step 1b9; see the note there. A project switching ramp workbooks between runs is
-- the failure that published a stale Harborlight plan on 09-14, and the nightly build is the
-- one that runs unattended, so it needs this fact at least as much as the by-hand path does.
-- ⚠⚠ READS MS_PLAN_SOURCE_STATUS (every tracked project) AND NOT A CHANGED-ONLY TABLE. A
-- `COPY INTO ... SINGLE = TRUE` over an EMPTY result writes NO FILE -- 0 rows, 0 bytes, nothing
-- on the stage -- and `plansrc` is in main.py EXPECTED, so a missing file is FATAL. "No project
-- changed source" is the normal state, so a changed-only unload would have killed the 06:15
-- build on its first quiet night. Verified by running it: the file was simply absent.
COPY INTO @GSHEET_MIRROR_STAGE/tracker/plansrc.csv
FROM (SELECT * FROM (select codename, verdict, prev_ext, cur_ext, prev_sheet_id, cur_sheet_id,
       prev_mod::string prev_mod, cur_mod::string cur_mod, prev_seen::string prev_seen
from MS_PLAN_SOURCE_STATUS
order by case verdict when 'REGRESSED' then 0 when 'MOVED' then 1 when 'NEW' then 2 else 3 end,
         codename) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- ramp_auto   (was 06_export_facts.py)
-- ⚠ MUST STAY IDENTICAL TO Q["ramp_auto"] IN 06_export_facts.py -- same 6 columns, same order.
-- Built in 01 step 1a. 07 reads it to GREY a project that MS_RAMP_XW admitted on its own but
-- that has no pipelines and no domain rules yet: it has a plan and no way to measure actives, so
-- a colour would be measuring our own setup rather than supply. Without this on the nightly path
-- an auto-admitted project bands a fake RED at 06:15 and reads as a recruiting miss.
-- This one IS in main.py EXPECTED: MS_RAMP_XW_AUTO is a full snapshot of every auto-admitted
-- row, so it is non-empty in normal operation, which also makes it the proof that this task ran.
COPY INTO @GSHEET_MIRROR_STAGE/tracker/ramp_auto.csv
FROM (SELECT * FROM (select ext, codename, in_tracker, source, has_pipelines, has_rules
from MS_RAMP_XW_AUTO order by codename) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- plan_unreadable   (was 06)
-- ⚠ MUST STAY IDENTICAL TO Q["plan_unreadable"] IN 06_export_facts.py -- same 5 columns, order.
-- Built in 01 step 1d2: a scored project whose workbook was read but yielded no usable week, so
-- 07 greys it with a reason naming the offending cell instead of banding it off a missing plan.
-- ⚠⚠ THIS TABLE IS EMPTY WHENEVER EVERY WORKBOOK PARSES, AND EMPTY IS THE HEALTHY STATE. A
-- `COPY INTO ... SINGLE = TRUE` over an empty result writes NO FILE (see the plansrc note
-- above), so this is DELIBERATELY NOT in main.py EXPECTED and 07 reads it with rd_opt(). Adding
-- it to EXPECTED would kill the 06:15 build on the first night after someone FIXES the workbook
-- that put a project here -- i.e. the build would break as a direct result of the problem being
-- solved. ramp_auto above carries the "did this task run" guarantee for both.
COPY INTO @GSHEET_MIRROR_STAGE/tracker/plan_unreadable.csv
FROM (SELECT * FROM (select codename, ext, sample_raw_week, rows_loaded, ramp_tab
from MS_PLAN_UNREADABLE order by codename) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- recency   (was 06_export_facts.py)
COPY INTO @GSHEET_MIRROR_STAGE/tracker/recency.csv
FROM (SELECT * FROM (
with last_sub as (
  select x.codename, max(v.created_at)::date last_sub
  from MS_XW_F x
  join (SELECT * RENAME (PIPELINE_ID AS PROJECT_ID) FROM SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION) s
       on s.project_id = x.project_id and not coalesce(s._fivetran_deleted, false)
  join SNORKEL_DB.RAW_PUBLIC_V.SUBMISSION_VERSION v
       on v.submission_id = s.submission_id and v.version_source_enum = 'SUBMISSION'
      and not coalesce(v._fivetran_deleted, false)
  where v.created_at >= dateadd('day', -120, current_date())
    and v.created_at >= coalesce(x.active_from, '1900-01-01'::date)   -- cutoff, 03 step 3t
    and v.created_at <  coalesce(x.active_to,   '9999-12-31'::date)
  group by 1),
cur as (select codename, count(distinct user_id) ecs_cur
        from MS_T7_COHORT_W where win = 'CUR' group by 1)
select c.codename, l.last_sub::string last_sub,
       datediff('day', l.last_sub, current_date()) days_silent, c.ecs_cur
from cur c join last_sub l on l.codename = c.codename
order by days_silent desc, c.ecs_cur desc) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- fcst_drivers   (2026-11-02, step 25 cols O..R)
-- Forecast supply at each plan domain's peak week + the levers behind it, from the LIVE demand-coverage model.
-- View DDL: 26_fcst_peak_drivers_view.sql. The coverage JSON reaches Snowflake by the nightly laptop sync
-- (DEMAND_FCST_SYNC_LOG); FC_SAVED_PT says how old it is and 25 prints it in the column header.
COPY INTO @GSHEET_MIRROR_STAGE/tracker/fcst_drivers.csv
FROM (SELECT * FROM (select codename, plan_domain, peak_wk::string peak_wk, need_peak, fc_match, fc_project,
             fc_sub, fc_week, fc_week_basis, fc_asof_week, fc_saved_pt, fc_need, fc_supply, a_now, a_tasking,
             b1_bench, b2_freed, c_recruiters, d_bpo, churn_wk1, fully_staffed, fc_last_week, fc_note,
             alloc_4wk, draws
      from MS_FCST_PEAK_DRIVERS_V) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;

-- ---------------------------------------------------------------- labels   (2026-11-02, step 25 Account / SDS columns)
-- Matt 11/02: "refresh the customer and dataset names". One customer + dataset per tracker codename from
-- MS_PROJECT_LABELS_V (31_project_labels_view.sql: Salesforce use case via UC_TRACKER_ROWS, small fallback). The
-- Active Projects dash reads the same view, so the two cannot disagree. A codename not in the view keeps its carried
-- labels. ⚠ UC_TRACKER_ROWS is not rebuilt nightly yet.
COPY INTO @GSHEET_MIRROR_STAGE/tracker/labels.csv
FROM (SELECT * FROM (select codename, account, dataset, source from MS_PROJECT_LABELS_V) ORDER BY ALL)
FILE_FORMAT = (FORMAT_NAME = MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE
OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;
