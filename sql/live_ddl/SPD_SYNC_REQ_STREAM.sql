-- Live definition of SNORKEL_DB.STRATEGY.SPD_SYNC_REQ_STREAM, read with GET_DDL on 12/14/2026 (Pacific time). A record of what is installed, not a script the night runs.
-- Tables: structure only, no rows. To change the object, edit this file, run it with ~/run_sql_file.py, and commit.
create or replace stream SNORKEL_DB.STRATEGY.SPD_SYNC_REQ_STREAM on table SPD_SYNC_REQ append_only = true;
