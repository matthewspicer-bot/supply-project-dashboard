-- 12/1 Matt (page comment on the Mystic Depot row): "Let's put Daedalus as the codename". Hand row in the codename list of record; the nightly mapping reads it.
create table if not exists SNORKEL_DB.STRATEGY.SPD_CODENAMES_BAK_1201 as select * from SNORKEL_DB.STRATEGY.SPD_CODENAMES;
insert into SNORKEL_DB.STRATEGY.SPD_CODENAMES (rec_id, codename, alt_name, source, decided_at) select 'rec758T5rxP0IPMz9', 'Daedalus', 'Mystic Depot', 'Matt, page comment 12/1', current_timestamp() where not exists (select 1 from SNORKEL_DB.STRATEGY.SPD_CODENAMES where rec_id='rec758T5rxP0IPMz9');
select rec_id, codename, alt_name, source from SNORKEL_DB.STRATEGY.SPD_CODENAMES where rec_id='rec758T5rxP0IPMz9';
