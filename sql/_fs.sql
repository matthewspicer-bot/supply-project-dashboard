create table if not exists SNORKEL_DB.STRATEGY.SPD_FIRST_SEEN (pkey string, first_seen timestamp_ltz);
insert into SNORKEL_DB.STRATEGY.SPD_FIRST_SEEN select j.pkey, iff(j.pkey = 'recbmtgu63znjiwcq', '2026-11-25 11:44:00 -08:00'::timestamp_ltz, '2026-11-24 14:30:00 -08:00'::timestamp_ltz) from SNORKEL_DB.STRATEGY.MS_PD_PROJ j where not exists (select 1 from SNORKEL_DB.STRATEGY.SPD_FIRST_SEEN f where f.pkey=j.pkey);
select pkey, first_seen::string fs from SNORKEL_DB.STRATEGY.SPD_FIRST_SEEN order by first_seen desc limit 3;
