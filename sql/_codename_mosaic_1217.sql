-- 12/17 (Matt/Erin): Whole Company Simulations (Airtable rec9SBrcYHopa9bmD, key 'mosaic') now has its ramp plan on the
-- platform, filed under the codename "Mosaic" (MS_PLAN_LONG_T7). The dashboard looks plans up by the project's main
-- codename, which was "Whole Company Simulations" (tracker map 11/24), so the plan never matched (has_plan false).
-- Swapped main and alternate codename. Earlier plan weeks under the old name stay in SPD_PLAN_HIST; the page keeps
-- the weeks it already published (planwk carry-over in job/main.py). Run by hand 12/17.
update SNORKEL_DB.STRATEGY.SPD_CODENAMES
set codename='Mosaic', alt_name='Whole Company Simulations', source='hand 12/17: plan now filed under Mosaic', decided_at=current_timestamp()
where rec_id='rec9SBrcYHopa9bmD' and codename='Whole Company Simulations';
