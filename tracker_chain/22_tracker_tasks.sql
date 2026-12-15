-- =====================================================================================
-- Tracker refresh, step 22: the server-side schedule.
--
-- ⭐⭐ 2026-09-08. Three tasks that do everything the laptop used to do up to the workbook:
-- rebuild the MS_* layer, rebuild the forecast layer, then unload all 26 build inputs to GCS.
-- The Cloud Run builder picks them up from the bucket with its own service account, so no
-- process outside Snowflake ever needs Snowflake credentials.
--
-- ⚠ A SEPARATE DAG ON ITS OWN CRON, deliberately -- NOT a child of EC_CONTACTED_STAGE_TASK.
-- Adding a child to an existing DAG means suspending its root, and that root already owns the
-- pre-allocation chain that works today. A new root at 05:15 costs 25 minutes of headroom after
-- the 04:45/04:50 jobs and touches nothing that currently runs.
--
-- ⚠ CREATE TASK grammar: COMMENT comes BEFORE AFTER. The reverse is a syntax error.
-- ⚠ THE SCRIPTS LIVE IN THE STAGE, NOT IN THESE TASK BODIES. EXECUTE IMMEDIATE FROM runs the
-- same files the laptop runs, so there is exactly one copy of the SQL. Re-upload the staged
-- copies whenever the local scripts change -- a task silently running last week's chainA is
-- the obvious failure mode here.
-- =====================================================================================
USE WAREHOUSE BI_WH;
USE SCHEMA SNORKEL_DB.STRATEGY;

CREATE OR REPLACE TASK TRACKER_CHAIN_A_TASK
  WAREHOUSE = BI_WH
  SCHEDULE = 'USING CRON 15 5 * * * America/New_York'
  COMMENT = 'Tracker: plan domains, Honeybee/Black Lodge synthesis, crosswalk+rules, actives, DP. Anchors roll themselves off CURRENT_DATE.'
AS EXECUTE IMMEDIATE FROM @GSHEET_MIRROR_STAGE/tracker/sql/chainA.sql;

CREATE OR REPLACE TASK TRACKER_CHAIN_B_TASK
  WAREHOUSE = BI_WH
  COMMENT = 'Tracker: allocation pipeline + rate/forecast layer.'
  AFTER TRACKER_CHAIN_A_TASK
AS EXECUTE IMMEDIATE FROM @GSHEET_MIRROR_STAGE/tracker/sql/chainB.sql;

CREATE OR REPLACE TASK TRACKER_UNLOAD_TASK
  WAREHOUSE = BI_WH
  COMMENT = 'Tracker: unload all 26 build inputs to gcs://snorkel-supply-allocations-mirror/tracker/.'
  AFTER TRACKER_CHAIN_B_TASK
AS EXECUTE IMMEDIATE FROM @GSHEET_MIRROR_STAGE/tracker/sql/unload.sql;

-- Children first, root last -- a resumed root with suspended children runs nothing downstream.
ALTER TASK TRACKER_UNLOAD_TASK RESUME;
ALTER TASK TRACKER_CHAIN_B_TASK RESUME;
ALTER TASK TRACKER_CHAIN_A_TASK RESUME;
