-- Snowflake tasks for the nightly dashboard job. Clocks, not a chain off the tracker's tasks, so nothing here can stall the tracker.
create or replace task SNORKEL_DB.STRATEGY.SPD_MAPPING_TASK warehouse = BI_WH schedule = 'USING CRON 45 4 * * * America/New_York'
  comment = 'Supply Project Dashboard: project list, codenames, pipeline mapping (report-only for the crosswalk).'
  as EXECUTE IMMEDIATE FROM @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/sql/mapping.sql;
create or replace task SNORKEL_DB.STRATEGY.SPD_NUMBERS_TASK warehouse = BI_WH schedule = 'USING CRON 40 5 * * * America/New_York'
  comment = 'Supply Project Dashboard: weekly counts from mapped pipelines. After the tracker chain (05:15 ET).'
  as EXECUTE IMMEDIATE FROM @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/sql/numbers.sql;
create or replace task SNORKEL_DB.STRATEGY.SPD_UNLOAD_TASK warehouse = BI_WH
  comment = 'Supply Project Dashboard: write build inputs to gs://snorkel-supply-allocations-mirror/spd/out/.'
  after SNORKEL_DB.STRATEGY.SPD_NUMBERS_TASK
  as EXECUTE IMMEDIATE FROM @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/sql/unload.sql;
alter task SNORKEL_DB.STRATEGY.SPD_UNLOAD_TASK resume;
alter task SNORKEL_DB.STRATEGY.SPD_NUMBERS_TASK resume;
alter task SNORKEL_DB.STRATEGY.SPD_MAPPING_TASK resume;
show tasks like 'SPD%' in schema SNORKEL_DB.STRATEGY;
