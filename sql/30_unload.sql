-- SPD_UNLOAD_TASK. Writes the dashboard's build inputs to gs://snorkel-supply-allocations-mirror/spd/out/.
-- A query with no rows writes no file, so clear the folder first: a missing file then means 'empty', never 'yesterday's'.
REMOVE @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/out/;
COPY INTO @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/out/week.csv FROM (select wk0::string wk0, to_varchar(convert_timezone('America/Los_Angeles', run_at), 'YYYY-MM-DD HH24:MI') run_pt, t7_from::string t7_from, t7_to::string t7_to, t7_plan_wk::string t7_plan_wk from SNORKEL_DB.STRATEGY.SPD_WEEK)
FILE_FORMAT = (FORMAT_NAME = SNORKEL_DB.STRATEGY.MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;
COPY INTO @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/out/proj.csv FROM (select j.pkey, p.rec_id, p.use_case, p.status, p.phase, p.owner, p.codename, p.has_code, p.alt_codenames, d.pod, to_varchar(convert_timezone('UTC', f.first_seen), 'YYYY-MM-DD"T"HH24:MI:SS"Z"') first_seen from SNORKEL_DB.STRATEGY.SPD_PROJ p join SNORKEL_DB.STRATEGY.MS_PD_PROJ j on j.tracker=p.codename left join SNORKEL_DB.STRATEGY.SPD_POD_NOW d on d.pkey=j.pkey left join SNORKEL_DB.STRATEGY.SPD_FIRST_SEEN f on f.pkey=j.pkey order by 1, 2)
FILE_FORMAT = (FORMAT_NAME = SNORKEL_DB.STRATEGY.MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;
COPY INTO @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/out/tot.csv FROM (select p.pkey, (select count(distinct user_id) from SNORKEL_DB.STRATEGY.MS_PD_COHORT c where c.pkey=p.pkey) active, (select count(*) from SNORKEL_DB.STRATEGY.MS_PD_DP d where d.pkey=p.pkey) dps, (select count(distinct user_id) from SNORKEL_DB.STRATEGY.MS_PD_COHORT_T7 c where c.pkey=p.pkey) active_t7, (select count(*) from SNORKEL_DB.STRATEGY.MS_PD_DP_T7 d where d.pkey=p.pkey) dps_t7 from SNORKEL_DB.STRATEGY.MS_PD_PROJ p)
FILE_FORMAT = (FORMAT_NAME = SNORKEL_DB.STRATEGY.MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;
COPY INTO @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/out/ad.csv FROM (select pkey, lab, n, b from SNORKEL_DB.STRATEGY.MS_PD_DOMN where k='a')
FILE_FORMAT = (FORMAT_NAME = SNORKEL_DB.STRATEGY.MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;
COPY INTO @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/out/dd.csv FROM (select pkey, lab, n, b from SNORKEL_DB.STRATEGY.MS_PD_DOMN where k='d')
FILE_FORMAT = (FORMAT_NAME = SNORKEL_DB.STRATEGY.MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;
COPY INTO @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/out/plan.csv FROM (select codename, plan_domain, dimension, sum(qty) qty, 'wk' b from SNORKEL_DB.STRATEGY.SPD_PLAN_HIST where week_start_date=(select wk0 from SNORKEL_DB.STRATEGY.SPD_WEEK) group by 1,2,3 union all select codename, plan_domain, dimension, sum(qty) qty, 't7' b from SNORKEL_DB.STRATEGY.SPD_PLAN_HIST where week_start_date=(select t7_plan_wk from SNORKEL_DB.STRATEGY.SPD_WEEK) group by 1,2,3)
FILE_FORMAT = (FORMAT_NAME = SNORKEL_DB.STRATEGY.MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;
COPY INTO @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/out/planwk.csv FROM (select codename, week_start_date::string wk, sum(qty) q from SNORKEL_DB.STRATEGY.SPD_PLAN_HIST where dimension='EC Headcount' group by 1,2)
FILE_FORMAT = (FORMAT_NAME = SNORKEL_DB.STRATEGY.MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;
COPY INTO @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/out/pdoms.csv FROM (select codename, plan_domain, sort_ord from SNORKEL_DB.STRATEGY.MS_PLAN_DOMAINS_T7 order by 1,3)
FILE_FORMAT = (FORMAT_NAME = SNORKEL_DB.STRATEGY.MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;
COPY INTO @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/out/pipes.csv FROM (select pkey, name, srcs, included, why from SNORKEL_DB.STRATEGY.MS_PD_PIPE_F order by 1, included desc, name)
FILE_FORMAT = (FORMAT_NAME = SNORKEL_DB.STRATEGY.MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;
COPY INTO @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/out/pipeact.csv FROM (select p.pkey, p.name, count(distinct c.user_id) n, c.b from SNORKEL_DB.STRATEGY.MS_PD_PIPE_F p join (select 'wk' b, pkey, pipeline_id, user_id from SNORKEL_DB.STRATEGY.MS_PD_COHORT union all select 't7', pkey, pipeline_id, user_id from SNORKEL_DB.STRATEGY.MS_PD_COHORT_T7) c on c.pipeline_id=p.pipeline_id and c.pkey=p.pkey group by 1,2,4)
FILE_FORMAT = (FORMAT_NAME = SNORKEL_DB.STRATEGY.MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;
COPY INTO @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/out/weekly.csv FROM (select pkey, wk::string wk, active from SNORKEL_DB.STRATEGY.MS_PD_WEEKLY where wk>='2026-08-03' and wk<=(select dateadd(day, 7, wk0) from SNORKEL_DB.STRATEGY.SPD_WEEK) order by 1,2)   -- 12/17 (Matt): includes the current week so far (week to date) for the deep-dive graph
FILE_FORMAT = (FORMAT_NAME = SNORKEL_DB.STRATEGY.MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;
COPY INTO @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/out/ec.csv FROM (select pkey, date_trunc('week', alloc_dt)::string aw, src, alloc_dom, date_trunc('week', convert_timezone('America/Los_Angeles', role_at))::date::string rw, date_trunc('week', convert_timezone('America/Los_Angeles', sub_at))::date::string sw, sub_dom, in_alloc from SNORKEL_DB.STRATEGY.MS_PD_EC)
FILE_FORMAT = (FORMAT_NAME = SNORKEL_DB.STRATEGY.MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;
COPY INTO @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/out/tabrows.csv FROM (select id, kind, project, rec_id, pipeline_id, plat_id, value, item, sub, ecs_14d, action, needs, why, rationale from SNORKEL_DB.STRATEGY.SPD_TAB_ROWS)
FILE_FORMAT = (FORMAT_NAME = SNORKEL_DB.STRATEGY.MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;
COPY INTO @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/out/upcoming.csv FROM (select key, name, pod, start_wk, peak, hrs, w0, w1, asof, bucket, sort, kind, names from SNORKEL_DB.STRATEGY.SPD_UPCOMING_SHOW_V order by bucket desc, sort)   -- 12/3: hand-picked list (SPD_UPCOMING_PICK, sql/05_upcoming_pick.sql), two groups
FILE_FORMAT = (FORMAT_NAME = SNORKEL_DB.STRATEGY.MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;
COPY INTO @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/out/fcst_range.csv FROM (select min(week_start_date)::string w0, max(week_start_date)::string w1, to_varchar(convert_timezone('America/Los_Angeles', max(released_at)), 'YYYY-MM-DD HH24:MI:SS') asof from SNORKEL_DB.STRATEGY.SPD_V3_FCST)
FILE_FORMAT = (FORMAT_NAME = SNORKEL_DB.STRATEGY.MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;
-- 12/2: projects that get the AI domain pass, and every domain a project's plans have listed (current or earlier)
COPY INTO @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/out/cls.csv FROM (select pkey from SNORKEL_DB.STRATEGY.MS_PD_CATS)
FILE_FORMAT = (FORMAT_NAME = SNORKEL_DB.STRATEGY.MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;
COPY INTO @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/out/pdall.csv FROM (select codename, plan_domain from SNORKEL_DB.STRATEGY.SPD_PLAN_HIST where qty > 0 and plan_domain is not null union select codename, plan_domain from SNORKEL_DB.STRATEGY.MS_PLAN_DOMAINS_T7 where plan_domain is not null)
FILE_FORMAT = (FORMAT_NAME = SNORKEL_DB.STRATEGY.MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE OVERWRITE = TRUE MAX_FILE_SIZE = 268435456;
-- written LAST: the build job starts only when this marker is newer than the last built page
COPY INTO @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/out/_done.csv FROM (select current_timestamp()::string done_at)
FILE_FORMAT = (FORMAT_NAME = SNORKEL_DB.STRATEGY.MS_TRACKER_CSV) HEADER = TRUE SINGLE = TRUE OVERWRITE = TRUE;
insert into SNORKEL_DB.STRATEGY.SPD_RUNLOG select 'unload', current_timestamp(), '17 files';
