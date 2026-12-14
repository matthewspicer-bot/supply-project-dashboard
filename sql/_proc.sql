create table if not exists SNORKEL_DB.STRATEGY.SPD_SYNC_REQ (requested_at timestamp_ltz, requested_by string, decisions variant, note string);
create or replace procedure SNORKEL_DB.STRATEGY.SPD_SYNC_REQUEST(DECISIONS variant, NOTE string)
returns string language sql execute as owner as
$$
begin
  insert into SNORKEL_DB.STRATEGY.SPD_SYNC_REQ select current_timestamp(), current_user(), :DECISIONS, :NOTE;
  return 'queued';
end
$$;
grant usage on procedure SNORKEL_DB.STRATEGY.SPD_SYNC_REQUEST(variant, string) to role "SNOWFLAKE-TRANSFORMER";
select 'ok' s;
