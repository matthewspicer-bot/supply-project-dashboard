update SNORKEL_DB.STRATEGY.SPD_FIRST_SEEN set first_seen = '2026-11-20 12:00:00 -08:00'::timestamp_ltz where pkey <> 'recbmtgu63znjiwcq';
EXECUTE IMMEDIATE FROM @SNORKEL_DB.STRATEGY.GSHEET_MIRROR_STAGE/spd/sql/unload.sql;
