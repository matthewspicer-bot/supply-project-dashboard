select label, customer, pod, plat_name from SNORKEL_DB.STRATEGY.SPD_AI_OUT;
select c.rec_id, pl.name, c.fit from SNORKEL_DB.STRATEGY.SPD_AI_PIPE_CACHE c join SNORKEL_DB.RAW_PUBLIC_V.PIPELINE pl on pl.pipeline_id=c.pipeline_id;
