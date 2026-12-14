-- Live definition of SNORKEL_DB.STRATEGY.SPD_JSON_FF, read with GET_DDL on 12/14/2026 (Pacific time). A record of what is installed, not a script the night runs.
-- Tables: structure only, no rows. To change the object, edit this file, run it with ~/run_sql_file.py, and commit.
CREATE OR REPLACE FILE FORMAT SNORKEL_DB.STRATEGY.SPD_JSON_FF
	TYPE = json
	NULL_IF = ()
COMMENT='Supply Project Dashboard: reads one built site file as a single JSON value'
;
