EXECUTE IMMEDIATE FROM @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/sql/mapping.sql;
EXECUTE IMMEDIATE FROM @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/sql/numbers.sql;
EXECUTE IMMEDIATE FROM @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/sql/unload.sql;
select step, to_varchar(convert_timezone('America/Los_Angeles', at), 'MM-DD HH24:MI') pt, note from SNORKEL_DB.STRATEGY.SPD_RUNLOG order by at desc limit 4;
select project, kind, item, action from SNORKEL_DB.STRATEGY.SPD_TAB_ROWS where needs order by kind, project;
select codename, pipeline, plat_name, ecs_14d from SNORKEL_DB.STRATEGY.SPD_MAP_CAND where action='map and count' order by 1;
select label, plat_name from SNORKEL_DB.STRATEGY.SPD_AI_OUT;
