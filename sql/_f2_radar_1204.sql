-- 12/4 (Matt): the "Allocation team radar" column on the Coverage page (Forecast 2.0, Demand assumptions tab) is saved in the page's own store
-- AND here, through F2_RADAR_SET, called by the page's Snowflake connector. The dashboard's upcoming list reads the open rows.
-- History is kept: a new value closes the open row (CLEARED_AT) and adds a new one; a clear only closes the open row. Nothing is deleted.
-- Open rows = CLEARED_AT is null (at most one per ROW_ID).
create table if not exists SNORKEL_DB.STRATEGY.F2_RADAR (
  row_id varchar,          -- Coverage page row id: slug of the forecast line (other work: F2_OTHER_DEMAND.PROJECT_OTHER_ID; deals: F2_DEAL_DEMAND.DEAL_ID)
  value varchar,           -- 'Waiting for contract signature' or 'Active conversation'
  row_name varchar, pod varchar,
  set_by varchar, set_by_name varchar, set_at timestamp_ltz,
  cleared_at timestamp_ltz, cleared_by varchar,
  logged_at timestamp_ltz, source varchar);

create or replace procedure SNORKEL_DB.STRATEGY.F2_RADAR_SET(J string)
returns string language sql execute as owner as
$$
declare rid string; v string; who string; whon string; n int;
begin
  if (try_parse_json(:J) is null) then return '{"ok":false,"message":"Bad request."}'; end if;
  rid := lower(trim(coalesce(try_parse_json(:J):row_id::string, '')));
  v := trim(coalesce(try_parse_json(:J):value::string, ''));
  who := left(coalesce(try_parse_json(:J):by::string, ''), 100);
  whon := left(coalesce(try_parse_json(:J):by_name::string, ''), 200);
  if (not regexp_like(:rid, '^[a-z0-9][a-z0-9|-]{0,299}$')) then return '{"ok":false,"message":"Bad row id."}'; end if;
  if (:v <> '' and :v not in ('Waiting for contract signature', 'Active conversation')) then return '{"ok":false,"message":"Value must be blank, Waiting for contract signature or Active conversation."}'; end if;
  select count(*) into :n from SNORKEL_DB.STRATEGY.F2_RADAR where row_id = :rid and cleared_at is null and value = :v;
  if (:v <> '' and :n > 0) then return '{"ok":true,"message":"Already set."}'; end if;
  update SNORKEL_DB.STRATEGY.F2_RADAR set cleared_at = current_timestamp(), cleared_by = :who where row_id = :rid and cleared_at is null;
  if (:v = '') then return '{"ok":true,"message":"Cleared."}'; end if;
  insert into SNORKEL_DB.STRATEGY.F2_RADAR
    select :rid, :v, left(try_parse_json(:J):row::string, 300), left(try_parse_json(:J):pod::string, 100), :who, :whon,
           coalesce(try_to_timestamp_ltz(try_parse_json(:J):at::string), current_timestamp()), null, null, current_timestamp(), 'Coverage page';
  return '{"ok":true,"message":"Saved."}';
end
$$;
grant usage on procedure SNORKEL_DB.STRATEGY.F2_RADAR_SET(string) to role "SNOWFLAKE-TRANSFORMER";
