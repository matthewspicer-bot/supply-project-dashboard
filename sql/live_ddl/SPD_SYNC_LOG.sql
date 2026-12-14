-- Live definition of SNORKEL_DB.STRATEGY.SPD_SYNC_LOG, read with GET_DDL on 12/14/2026 (Pacific time). A record of what is installed, not a script the night runs.
-- Tables: structure only, no rows. To change the object, edit this file, run it with ~/run_sql_file.py, and commit.
create or replace TABLE SNORKEL_DB.STRATEGY.SPD_SYNC_LOG (
	REQUESTED_AT TIMESTAMP_LTZ(9),
	REQUESTED_BY VARCHAR(16777216),
	NOTE VARCHAR(16777216),
	PICKED_UP_AT TIMESTAMP_LTZ(9)
);
