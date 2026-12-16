create or replace view SNORKEL_DB.STRATEGY.SPD_ROW_SETTING_V copy grants
comment = 'Outlook row settings for the Supply Project Dashboard. 12/13 Matt: tags are read live from AIN Forecast v3's control table AIN_V3_CTL_PAGE_RECORD (collection row_settings) in Snowflake. 12/16: v3 moved off PostgreSQL (frozen 12/15), so the old copy in spd/in/row_settings.json is no longer read. A row there wins over the copy published with the last v3 run when its date is the same or newer. Work packages come from the v3 run; for a row tagged since, from the v3 work package whose name matches the row id or row name (12/14), else the row id itself.'
as
with pg as (
  select item_key row_id, try_parse_json(value_json) data, coalesce(try_parse_json(value_json):at::string, '') pg_at
  from SNORKEL_DB.COWORK_SCRATCH.AIN_V3_CTL_PAGE_RECORD where collection = 'row_settings'),
pub as (select row_id, work_package_ids, tags, setting, coalesce(updated_at::string, setting:at::string, '') pub_at
        from SNORKEL_DB.COWORK_SCRATCH.AIN_V3_LIVE_ROW_SETTING),
nm as (select trim(regexp_replace(lower(label), '[^a-z0-9]+', '-'), '-') sid, array_agg(distinct work_package_id) ids
       from SNORKEL_DB.COWORK_SCRATCH.AIN_V3_LIVE_WORK_PACKAGE group by 1),
j as (select coalesce(pg.row_id, pub.row_id) row_id, pg.data, pg.pg_at, pub.work_package_ids, pub.tags pub_tags, pub.setting, pub.pub_at,
             pg.row_id is not null and (pub.row_id is null or pg.pg_at >= pub.pub_at) use_pg
      from pg full outer join pub on pub.row_id = pg.row_id),
jn as (select j.*, coalesce(n1.ids, n2.ids) name_ids from j
       left join nm n1 on n1.sid = j.row_id
       left join nm n2 on n2.sid = trim(regexp_replace(lower(j.data:row::string), '[^a-z0-9]+', '-'), '-'))
select row_id,
       coalesce(work_package_ids, name_ids, array_construct(row_id)) work_package_ids,
       iff(use_pg, coalesce(iff(is_array(data:tags), data:tags, null), try_parse_json(data:tag::string),
                            iff(nullif(data:tag::string, '') is null, array_construct(), array_construct(data:tag::string))),
           pub_tags) tags,
       iff(use_pg, data, setting) setting,
       iff(use_pg, pg_at, pub_at) updated_at,
       iff(use_pg, 'AIN Forecast v3 control table page_record', 'AIN Forecast v3 published run') tag_source
from jn;
select tag_source, count(*) n, count_if(array_size(tags) > 0) tagged from SNORKEL_DB.STRATEGY.SPD_ROW_SETTING_V group by 1;
select count(*) differs from SNORKEL_DB.STRATEGY.SPD_ROW_SETTING_V v join SNORKEL_DB.COWORK_SCRATCH.AIN_V3_LIVE_ROW_SETTING p using (row_id) where array_to_string(array_sort(v.tags), '|') <> array_to_string(array_sort(p.tags), '|');
select row_id, work_package_ids from SNORKEL_DB.STRATEGY.SPD_ROW_SETTING_V where row_id='sakana-ai-o1-sds';
select count(*) rows_total, count_if(work_package_ids[0]::string = row_id) unmatched from SNORKEL_DB.STRATEGY.SPD_ROW_SETTING_V;
