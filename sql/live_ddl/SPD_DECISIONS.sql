-- Live definition of SNORKEL_DB.STRATEGY.SPD_DECISIONS, read with GET_DDL on 12/14/2026 (Pacific time). A record of what is installed, not a script the night runs.
-- Tables: structure only, no rows. To change the object, edit this file, run it with ~/run_sql_file.py, and commit.
create or replace TABLE SNORKEL_DB.STRATEGY.SPD_DECISIONS (
	KIND VARCHAR(16777216),
	REC_ID VARCHAR(16777216),
	PIPELINE_ID VARCHAR(16777216),
	CODENAME VARCHAR(16777216),
	DECISION VARCHAR(16777216),
	DECIDED_BY VARCHAR(16777216),
	DECIDED_AT TIMESTAMP_LTZ(9)
);
