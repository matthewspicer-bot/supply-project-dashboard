-- SPD_UPCOMING_PICK: a small hand table for the dashboard's "Potential Upcoming Projects" list. Safe to re-run: it creates the table
-- only if missing and seeds it only when empty. It does NOT define the list's view: that is sql/upcoming_show_v3.sql (the one source).
--
-- Where the list comes from (since 12/13/2026): people tag rows on the AIN Forecast v3 site. The tags are read from its PostgreSQL
-- (page_record, collection row_settings) at each Airtable pull and each Refresh, merged with the tags of the last published v3 run in
-- view SPD_ROW_SETTING_V (sql/spd_row_setting_v.sql). Table SPD_UPCOMING_TAG_RULE says which tag puts a row under which heading and
-- the heading order. View SPD_UPCOMING_SHOW_V (sql/upcoming_show_v3.sql) turns tagged rows into list rows: other work (v3 kind 'other'
-- or 'plan') and sales deals (kind 'deal', sized as if signed). See CONTEXT.md, section 7.
--
-- What this table still does: it is NOT the list. Joined on key, it gives a pod (pod_override) to a row the tags pick, keeps old
-- keys (so notes saved under them still show), and keeps old names in NAMES (name_override) so notes carry over. Its bucket, sort and
-- decided columns are no longer read. kind 'other' = forecast other work, kind 'deal' = a sales deal. Seeded 12/3 (Matt and Nina call).
create table if not exists SNORKEL_DB.STRATEGY.SPD_UPCOMING_PICK (key varchar, bucket varchar, sort int, kind varchar, deal_name varchar, name_override varchar, pod_override varchar, decided varchar);
insert into SNORKEL_DB.STRATEGY.SPD_UPCOMING_PICK select * from values
('up_gondolin','Waiting for contract signature',1,'other',null,null,null,'Matt + Nina call 12/3'),
('up_realworld','Waiting for contract signature',2,'other',null,'Real World / Gerbil (Google CAD dataset)',null,'Matt + Nina call 12/3'),
('up_kiwifruit_parents','Waiting for contract signature',3,'other',null,null,null,'Matt + Nina call 12/3; Matt: Kiwifruit Parents only'),
('up_tb_ed_6','Waiting for contract signature',4,'other',null,null,null,'Matt + Nina call 12/3: TB Ed 6 (Terminal Bench edition for Google)'),
('up_ale_full','Waiting for contract signature',5,'other',null,null,null,'Matt + Nina call 12/3'),
('dl_google_o69','Active conversations',1,'deal','[Google] - O69 - BDD - Multi-Agent & Parallel Task Collection [Via O64 Umbrella]','Google Long Horizon (multi-agent and parallel tasks)','SWE','Matt + Nina call 12/3'),
('dl_perplexity_o10','Active conversations',2,'deal','[Perplexity AI] - O10 - BDD - Custom Computer Use Tasks','Perplexity computer-use tasks',null,'Matt + Nina call 12/3'),
('dl_nvidia_safety','Active conversations',3,'deal','[NVIDIA] - O07 - BDD - Safety Evals (+ harmbench)','NVIDIA cybersecurity safety evals','SWE','Matt + Nina call 12/3: pod moves to SWE'),
('dl_alibaba_hle','Active conversations',4,'deal','[Alibaba] - O43 - BDD - HLE Diamond','Alibaba HLE Diamond trial',null,'Matt + Nina call 12/3'),
('dl_alibaba_tide','Active conversations',5,'deal','[Alibaba] - O28 - BDD - TIDE (Cowork RL): General RL + Weakness + Skills','Alibaba TIDE Cowork, with the Chinese-lawyer legal work','Enterprise Environments','Matt + Nina call 12/3: one row; legal duplicate folded in') t
where not exists (select 1 from SNORKEL_DB.STRATEGY.SPD_UPCOMING_PICK);
