EXECUTE IMMEDIATE FROM @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/sql/mapping.sql;
select kind, action, needs, count(*) n from SNORKEL_DB.STRATEGY.SPD_TAB_ROWS group by 1,2,3 order by 1,2;
select codename, has_code, alt_codenames, status, left(use_case, 60) use_case from SNORKEL_DB.STRATEGY.SPD_PROJ where rec_id not in (select rec_id from SNORKEL_DB.STRATEGY.SPD_KEYS);
select project, kind, item, action from SNORKEL_DB.STRATEGY.SPD_TAB_ROWS where needs order by kind, project;
