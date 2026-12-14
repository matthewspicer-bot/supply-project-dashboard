create or replace view SNORKEL_DB.STRATEGY.SPD_UPCOMING_SHOW_V copy grants as
with rule as (select lower(trim(tag)) tag, bucket, bucket_sort from SNORKEL_DB.STRATEGY.SPD_UPCOMING_TAG_RULE),
-- Outlook tags: SPD_ROW_SETTING_V (AIN Forecast v3 PostgreSQL page_record, read at each pull and Refresh; the last published v3 run where that is older)
sx as (select s.row_id, x.value::string work_package_id from SNORKEL_DB.STRATEGY.SPD_ROW_SETTING_V s, lateral flatten(s.work_package_ids) x),
wp as (select sx.row_id, w.work_package_id, w.kind, w.label, w.pod
       from sx join SNORKEL_DB.COWORK_SCRATCH.AIN_V3_LIVE_WORK_PACKAGE w on w.work_package_id = sx.work_package_id),
wpn as (select row_id, min(label) label, min(pod) pod, count(*) n from wp group by 1),
st as (select s.row_id, s.setting, t.value::string tagv from SNORKEL_DB.STRATEGY.SPD_ROW_SETTING_V s, lateral flatten(input => s.tags) t),
r as (select s.row_id, g.tag value, coalesce(s.setting:row::string, iff(n.n = 1, n.label, null)) row_name,
             coalesce(nullif(s.setting:pod::string, '(no pod)'), n.pod) pod, g.bucket, g.bucket_sort
      from st s join rule g on g.tag = lower(trim(s.tagv))
      left join wpn n on n.row_id = s.row_id
      qualify row_number() over (partition by s.row_id order by g.bucket_sort, g.bucket) = 1),      -- a row with two such tags: once, under the first heading
u as (select u.*, iff(fc_project ilike 'other:%', substr(fc_project, 7), trim(regexp_replace(lower(fc_project), '[^a-z0-9]+', '-'), '-')) s1,
             trim(regexp_replace(lower(fc_name), '[^a-z0-9]+', '-'), '-') s2 from SNORKEL_DB.STRATEGY.SPD_UPCOMING u),
-- other work named in v3 (was F2_OTHER_DEMAND). 12/14: also work counted from a filed plan: v3 moved some described work
-- (Gondolin) to its filed ramp plan, and a tagged row must not leave the list because of how the forecast counts it.
od as (select row_id sid, min(label) name, min(pod) pod from wp where kind in ('other', 'plan') group by 1),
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
