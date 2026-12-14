-- Live definition of SNORKEL_DB.STRATEGY.SPD_UPCOMING_TAG_RULE, read with GET_DDL on 12/14/2026 (Pacific time). A record of what is installed, not a script the night runs.
-- Tables: structure only, no rows. To change the object, edit this file, run it with ~/run_sql_file.py, and commit.
create or replace TABLE SNORKEL_DB.STRATEGY.SPD_UPCOMING_TAG_RULE (
	TAG VARCHAR(16777216),
	BUCKET VARCHAR(16777216),
	BUCKET_SORT FLOAT
)COMMENT='Supply Project Dashboard: which Outlook tags put a row under which Upcoming heading, and the heading order. Copied from F2_GENERAL DASHBOARD_UPCOMING_TAG on 12/13 so the dashboard owns its rules.'
;
