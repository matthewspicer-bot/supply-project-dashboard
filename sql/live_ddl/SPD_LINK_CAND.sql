-- Live definition of SNORKEL_DB.STRATEGY.SPD_LINK_CAND, read with GET_DDL on 12/14/2026 (Pacific time). A record of what is installed, not a script the night runs.
-- Tables: structure only, no rows. To change the object, edit this file, run it with ~/run_sql_file.py, and commit.
create or replace TABLE SNORKEL_DB.STRATEGY.SPD_LINK_CAND (
	PROJECT VARCHAR(16777216),
	REC_ID VARCHAR(16777216),
	PLAT_NAME VARCHAR(16777216),
	PLAT_ID VARCHAR(36),
	PUBLISHED NUMBER(13,0),
	WOULD_COUNT NUMBER(13,0),
	ECS_14D NUMBER(18,0),
	PIPELINES VARCHAR(16777216)
);
