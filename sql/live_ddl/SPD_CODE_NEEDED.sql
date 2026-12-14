-- Live definition of SNORKEL_DB.STRATEGY.SPD_CODE_NEEDED, read with GET_DDL on 12/14/2026 (Pacific time). A record of what is installed, not a script the night runs.
-- Tables: structure only, no rows. To change the object, edit this file, run it with ~/run_sql_file.py, and commit.
create or replace view SNORKEL_DB.STRATEGY.SPD_CODE_NEEDED(
	REC_ID,
	USE_CASE,
	STATUS,
	OWNER
) COMMENT='Supply Project Dashboard: Airtable projects with no codename and no suggestion yet. Read by the Claude codename search task.'
 as
select p.rec_id, max(p.use_case) use_case, max(p.status) status, max(p.owner) owner
from SNORKEL_DB.STRATEGY.SPD_PROJ p left join SNORKEL_DB.STRATEGY.SPD_CODE_SUGGEST_IN s on s.rec_id = p.rec_id
where not p.has_code and s.rec_id is null group by 1;
