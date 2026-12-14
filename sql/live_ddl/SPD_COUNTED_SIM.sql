-- Live definition of SNORKEL_DB.STRATEGY.SPD_COUNTED_SIM, read with GET_DDL on 12/14/2026 (Pacific time). A record of what is installed, not a script the night runs.
-- Tables: structure only, no rows. To change the object, edit this file, run it with ~/run_sql_file.py, and commit.
create or replace TABLE SNORKEL_DB.STRATEGY.SPD_COUNTED_SIM (
	CODENAME VARCHAR(16777216),
	PIPELINE_ID VARCHAR(36),
	SRC VARCHAR(24),
	ACTIVE_FROM DATE,
	ACTIVE_TO DATE
);
