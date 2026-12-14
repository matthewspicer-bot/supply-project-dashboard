-- Live definition of SNORKEL_DB.STRATEGY.MS_PD_LAB, read with GET_DDL on 12/14/2026 (Pacific time). A record of what is installed, not a script the night runs.
-- Tables: structure only, no rows. To change the object, edit this file, run it with ~/run_sql_file.py, and commit.
create or replace TABLE SNORKEL_DB.STRATEGY.MS_PD_LAB (
	PKEY VARCHAR(200),
	SUBMISSION_ID VARCHAR(36),
	LAB VARCHAR(16777216)
);
