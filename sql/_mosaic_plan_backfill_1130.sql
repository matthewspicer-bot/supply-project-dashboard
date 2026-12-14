-- 11/30 (Matt): Mosaic (Whole Company Simulations) plan weeks 11/09 + 11/16 left the tracker plan table before SPD_PLAN_HIST started saving, so the dashboard never had them. One-off backfill from the ramp plan view. Adds rows only.
create or replace table SNORKEL_DB.STRATEGY.SPD_PLAN_HIST_BAK_1130 clone SNORKEL_DB.STRATEGY.SPD_PLAN_HIST;
insert into SNORKEL_DB.STRATEGY.SPD_PLAN_HIST
select 'Whole Company Simulations', level, dimension, week_start_date, sum(qty), current_timestamp()
from SNORKEL_DB.STRATEGY.MS_RAMP_PLANS_V
where external_project_name='[(Internal) Snorkel DaaS] Whole Company Simulations' and dimension in ('EC Headcount','Datapoints') and level<>'Project_Level'
  and not exists (select 1 from SNORKEL_DB.STRATEGY.SPD_PLAN_HIST h where h.codename='Whole Company Simulations')
group by 2,3,4;
select week_start_date, dimension, count(*) domains, sum(qty) q from SNORKEL_DB.STRATEGY.SPD_PLAN_HIST where codename='Whole Company Simulations' group by 1,2 order by 1,2;
