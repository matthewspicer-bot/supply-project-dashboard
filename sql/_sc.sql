select listagg(column_name||' '||data_type, ', ') within group (order by ordinal_position) cols from SNORKEL_DB.INFORMATION_SCHEMA.COLUMNS where table_schema='STRATEGY' and table_name='SUPPLY_PROJECT_SCOPE';
select listagg(column_name||' '||data_type, ', ') within group (order by ordinal_position) cols from SNORKEL_DB.INFORMATION_SCHEMA.COLUMNS where table_schema='STRATEGY' and table_name='MS_XWALK_CUTOFF';
select exclude_reason, in_scope, count(*) n from SNORKEL_DB.STRATEGY.SUPPLY_PROJECT_SCOPE group by 1,2 order by 3 desc limit 12;
