-- Live definition of SNORKEL_DB.STRATEGY.SPD_SYNC_TASK, read with GET_DDL on 12/14/2026 (Pacific time). A record of what is installed, not a script the night runs.
-- Tables: structure only, no rows. To change the object, edit this file, run it with ~/run_sql_file.py, and commit.
create or replace task SNORKEL_DB.STRATEGY.SPD_SYNC_TASK
	warehouse=BI_WH
	schedule='1 MINUTE'
	COMMENT='Supply Project Dashboard: starts the chain when the Sync now button on the approvals tab queues a request.'
	when system$stream_has_data('SNORKEL_DB.STRATEGY.SPD_SYNC_REQ_STREAM')
	as insert into SNORKEL_DB.STRATEGY.SPD_SYNC_LOG select requested_at, requested_by, note, current_timestamp() from SNORKEL_DB.STRATEGY.SPD_SYNC_REQ_STREAM;
