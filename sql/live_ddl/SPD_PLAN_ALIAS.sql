-- Live definition of SNORKEL_DB.STRATEGY.SPD_PLAN_ALIAS, read with GET_DDL on 12/14/2026 (Pacific time). A record of what is installed, not a script the night runs.
-- Tables: structure only, no rows. To change the object, edit this file, run it with ~/run_sql_file.py, and commit.
create or replace TABLE SNORKEL_DB.STRATEGY.SPD_PLAN_ALIAS (
	FROM_NAME VARCHAR(16777216),
	CODENAME VARCHAR(16777216)
)COMMENT='Supply Project Dashboard: forecast name aliases (FROM_NAME -> CODENAME) used to link forecast projects to dashboard projects. Copied 2026-12-13 from Forecast 2.0 F2_PLAN_ALIAS when Forecast 2.0 was retired; edit here.'
;
