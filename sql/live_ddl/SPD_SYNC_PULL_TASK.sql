-- Live definition of SNORKEL_DB.STRATEGY.SPD_SYNC_PULL_TASK, read with GET_DDL on 12/14/2026 (Pacific time). A record of what is installed, not a script the night runs.
-- Tables: structure only, no rows. To change the object, edit this file, run it with ~/run_sql_file.py, and commit.
create or replace task SNORKEL_DB.STRATEGY.SPD_SYNC_PULL_TASK
	warehouse=BI_WH
	COMMENT='Supply Project Dashboard sync/refresh: fresh Airtable project list before mapping (12/13).'
	after SNORKEL_DB.STRATEGY.SPD_SYNC_TASK
	as call SNORKEL_DB.STRATEGY.SPD_PULL_WAIT();
