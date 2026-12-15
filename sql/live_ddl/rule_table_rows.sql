-- Rows of the two hand-kept rule tables, read from Snowflake on 12/15/2026 (Pacific time).
-- Their structure is in SPD_UPCOMING_TAG_RULE.sql and SPD_PLAN_ALIAS.sql in this folder. Nothing the night runs recreates these rows.
-- To change a rule: edit this file, run it with ~/run_sql_file.py (it replaces every row), and commit.

-- Which tag on the AIN Forecast v3 site puts a row on the dashboard's "Potential Upcoming Projects" list, under which heading, in which order.
begin;
delete from SNORKEL_DB.STRATEGY.SPD_UPCOMING_TAG_RULE;
insert into SNORKEL_DB.STRATEGY.SPD_UPCOMING_TAG_RULE (TAG, BUCKET, BUCKET_SORT) values
  ('Waiting for Contract Signature', 'Waiting for contract signature', 1),
  ('Active Conversation',            'Active conversations',           2);
commit;

-- Forecast names that should link to a dashboard codename (copied 12/13 from Forecast 2.0's alias list).
begin;
delete from SNORKEL_DB.STRATEGY.SPD_PLAN_ALIAS;
insert into SNORKEL_DB.STRATEGY.SPD_PLAN_ALIAS (FROM_NAME, CODENAME) values
  ('Daedalus',                                  'Mystic Depot (DIU)'),
  ('[DIU] Mystic Depot Benchmark Development',  'Mystic Depot (DIU)');
commit;
