-- Live definition of SNORKEL_DB.STRATEGY.SPD_UNLOAD_TASK, read with GET_DDL on 12/14/2026 (Pacific time). A record of what is installed, not a script the night runs.
-- Tables: structure only, no rows. To change the object, edit this file, run it with ~/run_sql_file.py, and commit.
create or replace task SNORKEL_DB.STRATEGY.SPD_UNLOAD_TASK
	warehouse=BI_WH
	COMMENT='Supply Project Dashboard: write build inputs to gs://snorkel-supply-allocations-mirror/spd/out/.'
	after SNORKEL_DB.STRATEGY.SPD_NUMBERS_TASK
	as EXECUTE IMMEDIATE FROM @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/sql/unload.sql;
