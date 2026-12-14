-- Live definition of SNORKEL_DB.STRATEGY.SPD_CODENAMES, read with GET_DDL on 12/14/2026 (Pacific time). A record of what is installed, not a script the night runs.
-- Tables: structure only, no rows. To change the object, edit this file, run it with ~/run_sql_file.py, and commit.
create or replace TABLE SNORKEL_DB.STRATEGY.SPD_CODENAMES (
	REC_ID VARCHAR(16777216),
	CODENAME VARCHAR(16777216),
	ALT_NAME VARCHAR(16777216),
	SOURCE VARCHAR(16777216),
	DECIDED_AT TIMESTAMP_LTZ(9)
);
