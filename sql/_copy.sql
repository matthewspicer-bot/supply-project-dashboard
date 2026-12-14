create or replace table SNORKEL_DB.STRATEGY.SPD_USE_CASE_MAP_COPY as select use_case_name, engagement_id, engagement_name, project_id pipeline_id, resolution_tier, current_timestamp() copied_at from SNORKEL_DB.CLEARWATER_SANDBOX.V_PROJECT_USE_CASE_MAP;
select count(*) n, count(distinct engagement_id) projects from SNORKEL_DB.STRATEGY.SPD_USE_CASE_MAP_COPY;
