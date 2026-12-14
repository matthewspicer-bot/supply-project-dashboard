-- Live definition of SNORKEL_DB.STRATEGY.SPD_NUMBERS_TASK, read with GET_DDL on 12/14/2026 (Pacific time). A record of what is installed, not a script the night runs.
-- Tables: structure only, no rows. To change the object, edit this file, run it with ~/run_sql_file.py, and commit.
create or replace task SNORKEL_DB.STRATEGY.SPD_NUMBERS_TASK
	warehouse=BI_WH
	schedule='USING CRON 40 5 * * * America/New_York'
	COMMENT='Supply Project Dashboard: weekly counts from mapped pipelines. After the tracker chain (05:15 ET).'
	as EXECUTE IMMEDIATE FROM @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/sql/numbers.sql;
