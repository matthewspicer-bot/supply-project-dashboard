-- 12/10 (Matt: "The current tags on demand assumptions tab are meant to be used as the status that then determines what shows up on the projects 2.0
-- dashboard ... ensure the project dash reads these tags"): the dashboard's "Potential Upcoming Projects" list comes from the TAGS people set on the
-- Demand tab of the 12-week forecast Coverage page (table F2_PAGE_ROW_SETTING, column TAG, a list as text). Which tag puts a row on the list, and
-- under which heading, are rule rows of the forecast's general rules: F2_GENERAL, assumption DASHBOARD_UPCOMING_TAG, KEY_1 = the tag (capital
-- letters ignored), VALUE_TEXT = the heading, VALUE_NUM = the order of the headings. A row with two such tags shows once, under the heading that
-- comes first. No tag and no heading is typed here. To add a heading or change a tag: change the rule rows through the forecast inbox.
-- Until 12/10 the list read the table F2_RADAR, fed by the row's status, a field the page stopped showing on 12/7; a tag did nothing.
-- F2_RADAR is kept, and nothing reads it.
-- This hand table (12/3 Matt + Nina call) is NOT the list: it only gives a pod (pod_override) to a row the tags pick, or its old key so notes carry,
-- joined on key. Its bucket, sort and decided columns are not read any more. kind 'other' = a forecast "other work" row (key from SPD_UPCOMING); kind 'deal' = a sales deal (figures from F2_DEAL_DEMAND, sized as if signed).
create table if not exists SNORKEL_DB.STRATEGY.SPD_UPCOMING_PICK (key varchar, bucket varchar, sort int, kind varchar, deal_name varchar, name_override varchar, pod_override varchar, decided varchar);
insert into SNORKEL_DB.STRATEGY.SPD_UPCOMING_PICK select * from values
('up_gondolin','Waiting for contract signature',1,'other',null,null,null,'Matt + Nina call 12/3'),
('up_realworld','Waiting for contract signature',2,'other',null,'Real World / Gerbil (Google CAD dataset)',null,'Matt + Nina call 12/3'),
('up_kiwifruit_parents','Waiting for contract signature',3,'other',null,null,null,'Matt + Nina call 12/3; Matt: Kiwifruit Parents only'),
('up_tb_ed_6','Waiting for contract signature',4,'other',null,null,null,'Matt + Nina call 12/3: TB Ed 6 (Terminal Bench edition for Google)'),
('up_ale_full','Waiting for contract signature',5,'other',null,null,null,'Matt + Nina call 12/3'),
('dl_google_o69','Active conversations',1,'deal','[Google] - O69 - BDD - Multi-Agent & Parallel Task Collection [Via O64 Umbrella]','Google Long Horizon (multi-agent and parallel tasks)','SWE','Matt + Nina call 12/3'),
('dl_perplexity_o10','Active conversations',2,'deal','[Perplexity AI] - O10 - BDD - Custom Computer Use Tasks','Perplexity computer-use tasks',null,'Matt + Nina call 12/3'),
('dl_nvidia_safety','Active conversations',3,'deal','[NVIDIA] - O07 - BDD - Safety Evals (+ harmbench)','NVIDIA cybersecurity safety evals','SWE','Matt + Nina call 12/3: pod moves to SWE'),
('dl_alibaba_hle','Active conversations',4,'deal','[Alibaba] - O43 - BDD - HLE Diamond','Alibaba HLE Diamond trial',null,'Matt + Nina call 12/3'),
('dl_alibaba_tide','Active conversations',5,'deal','[Alibaba] - O28 - BDD - TIDE (Cowork RL): General RL + Weakness + Skills','Alibaba TIDE Cowork, with the Chinese-lawyer legal work','Enterprise Environments','Matt + Nina call 12/3: one row; legal duplicate folded in') t
where not exists (select 1 from SNORKEL_DB.STRATEGY.SPD_UPCOMING_PICK);
-- What the section shows: every row the allocation team tagged on the Coverage page with a tag the rule rows name, matched to the forecast.
--   other work: Coverage row id = slug of F2_OTHER_DEMAND.PROJECT_OTHER_ID = SPD_UPCOMING.FC_PROJECT without 'other:' (or slug of the line name, e.g. Kiwifruit
--               sits under project 'Kora'). Key and figures from SPD_UPCOMING. A row the forecast has at 0 hours is not in SPD_UPCOMING: it still shows,
--               key from SPD_OTHER_RAMP (else up_<slug>), figures empty (the page shows TBD).
--   deals:      Coverage row id = F2_DEAL_DEMAND.DEAL_ID (part before any '|', or with '--<pod>' added). Figures sized as if signed, as before.
--               Key = the hand table's key for that deal name, else dl_<slug>.
--   Not shown: a tagged row that is already a dashboard project (in SPD_FCST_MATCH), and a tagged row with no forecast match (listed by the last query below).
-- 12/7 (Nina via Matt): the name shown = the row's name on the 12-week forecast Coverage page (F2_PAGE_ROW_SETTING.ROW_NAME, as the page sent it with the row's last save), never name_override.
--   name_override is kept only inside NAMES so old notes still carry over.
-- Order inside each group: start week, earliest first; no start last; then name.
-- 12/13: the view below reads AIN Forecast v3 (tags from AIN_V3_LIVE_ROW_SETTING, names and pods from AIN_V3_LIVE_WORK_PACKAGE, deal hours from AIN_V3_LIVE_DEMAND, heading rules from SPD_UPCOMING_TAG_RULE). The Forecast 2.0 version is in 05_upcoming_pick.pre_v3_1213.sql and backup_1213/.
create or replace view SNORKEL_DB.STRATEGY.SPD_UPCOMING_SHOW_V copy grants as
with rule as (select lower(trim(tag)) tag, bucket, bucket_sort from SNORKEL_DB.STRATEGY.SPD_UPCOMING_TAG_RULE),
-- Outlook tags come from AIN Forecast v3: the settings published with the live release (cutover copy plus later page edits)
sx as (select s.row_id, x.value::string work_package_id from SNORKEL_DB.COWORK_SCRATCH.AIN_V3_LIVE_ROW_SETTING s, lateral flatten(s.work_package_ids) x),
wp as (select sx.row_id, w.work_package_id, w.kind, w.label, w.pod
       from sx join SNORKEL_DB.COWORK_SCRATCH.AIN_V3_LIVE_WORK_PACKAGE w on w.work_package_id = sx.work_package_id),
wpn as (select row_id, min(label) label, min(pod) pod, count(*) n from wp group by 1),
st as (select s.row_id, s.setting, t.value::string tagv from SNORKEL_DB.COWORK_SCRATCH.AIN_V3_LIVE_ROW_SETTING s, lateral flatten(input => s.tags) t),
r as (select s.row_id, g.tag value, coalesce(s.setting:row::string, iff(n.n = 1, n.label, null)) row_name,
             coalesce(nullif(s.setting:pod::string, '(no pod)'), n.pod) pod, g.bucket, g.bucket_sort
      from st s join rule g on g.tag = lower(trim(s.tagv))
      left join wpn n on n.row_id = s.row_id
      qualify row_number() over (partition by s.row_id order by g.bucket_sort, g.bucket) = 1),      -- a row with two such tags: once, under the first heading
u as (select u.*, iff(fc_project ilike 'other:%', substr(fc_project, 7), trim(regexp_replace(lower(fc_project), '[^a-z0-9]+', '-'), '-')) s1,
             trim(regexp_replace(lower(fc_name), '[^a-z0-9]+', '-'), '-') s2 from SNORKEL_DB.STRATEGY.SPD_UPCOMING u),
-- other work named in v3 (was F2_OTHER_DEMAND)
od as (select row_id sid, min(label) name, min(pod) pod from wp where kind in ('other', 'plan') group by 1),   -- 12/14: plan-backed rows too (Gondolin)
orr as (select trim(regexp_replace(lower(project), '[^a-z0-9]+', '-'), '-') sid, max(key) key, max(name) name from SNORKEL_DB.STRATEGY.SPD_OTHER_RAMP group by 1),
dash as (select distinct trim(regexp_replace(lower(project), '[^a-z0-9]+', '-'), '-') sid from SNORKEL_DB.STRATEGY.SPD_FCST_MATCH where project not ilike 'other:%'),
      -- 12/13: v3 keys other work as other:<id>, which can equal a tagged row's id (Kiwifruit, under dashboard project Kora). Only non-other forecast keys hide a tagged row.
-- deal demand if won, from the v3 'all win' scenario (was F2_DEAL_DEMAND)
dwk as (select wp.row_id, d.week_start, sum(d.need_hours) hrs, sum(d.need_experts) experts
        from wp join SNORKEL_DB.COWORK_SCRATCH.AIN_V3_LIVE_DEMAND d on d.work_package_id = wp.work_package_id and d.scenario = 'all win'
        where wp.kind = 'deal' group by 1, 2),
dl as (select k.row_id did, min(w.label) name, min(w.pod) pod, min(iff(k.hrs > 0, k.week_start, null)) start_wk,
              round(max(iff(k.hrs > 0, k.experts, null))) peak, round(sum(k.hrs)) hrs
       from dwk k join wp w on w.row_id = k.row_id and w.kind = 'deal' group by 1),
oth as (select r.*, 'other' kind, coalesce(u.key, orr.key, 'up_' || replace(r.row_id, '-', '_')) key, coalesce(u.name, orr.name, od.name, r.row_name) base_name,
               coalesce(u.pod, od.pod, r.pod) base_pod, u.start_wk, u.peak, u.hrs, array_construct_compact(u.fc_project, u.fc_codename, u.fc_name, u.name, od.name) nm
        from r left join u on r.row_id in (u.s1, u.s2) left join od on od.sid = r.row_id left join orr on orr.sid = r.row_id
        where (u.key is not null or od.sid is not null) and r.row_id not in (select sid from dash)
        qualify row_number() over (partition by r.row_id order by iff(r.row_id = u.s1, 0, 1)) = 1),
dea as (select r.*, 'deal' kind, coalesce(p.key, 'dl_' || replace(left(dl.did, 60), '-', '_')) key, dl.name base_name, coalesce(dl.pod, r.pod) base_pod,
               dl.start_wk::string start_wk, dl.peak, dl.hrs, array_construct(dl.name) nm
        from r join dl on r.row_id = dl.did
        left join (select deal_name, max(key) key from SNORKEL_DB.STRATEGY.SPD_UPCOMING_PICK where kind = 'deal' group by 1) p on p.deal_name = dl.name),
a as (select * from oth union all select * from dea)
select a.key, a.bucket, row_number() over (partition by a.bucket order by a.start_wk nulls last, coalesce(a.row_name, a.base_name, a.key)) sort, a.kind,
       coalesce(a.row_name, a.base_name, a.key) name, coalesce(p.pod_override, a.base_pod) pod, a.start_wk, a.peak, a.hrs,
       (select max(w0) from SNORKEL_DB.STRATEGY.SPD_UPCOMING) w0, (select max(w1) from SNORKEL_DB.STRATEGY.SPD_UPCOMING) w1, (select max(asof) from SNORKEL_DB.STRATEGY.SPD_UPCOMING) asof,
       -- every name this row goes by, joined with a pipe: the nightly Slack task uses them to carry the row's note to the dashboard project it becomes
       array_to_string(array_distinct(array_cat(a.nm, array_construct_compact(p.name_override))), ' | ') names,
       a.row_id radar_row_id,      -- the Outlook row's id (the column keeps its old name for the queries that read it)
       a.bucket_sort      -- the order of the headings, from the rule rows
from a left join SNORKEL_DB.STRATEGY.SPD_UPCOMING_PICK p on p.key = a.key;
