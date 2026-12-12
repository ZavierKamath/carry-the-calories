-- Run as the database owner. Never expose this schema through the Supabase API.
BEGIN;
CREATE SCHEMA IF NOT EXISTS carry_debug;
REVOKE ALL ON SCHEMA carry_debug FROM PUBLIC, anon, authenticated;
CREATE TABLE IF NOT EXISTS carry_debug.events (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    created_at timestamptz NOT NULL DEFAULT now(),
    session_id uuid NOT NULL,
    event text NOT NULL,
    details jsonb NOT NULL,
    audio bytea,
    payload_bytes integer NOT NULL CHECK (payload_bytes BETWEEN 1 AND 2097152)
);
ALTER TABLE carry_debug.events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON carry_debug.events FROM PUBLIC, anon, authenticated;
CREATE INDEX IF NOT EXISTS carry_debug_session ON carry_debug.events(session_id, id);
CREATE EXTENSION IF NOT EXISTS pg_cron;
SELECT cron.schedule('carry-expire-debug', '17 * * * *',
    $$DELETE FROM carry_debug.events WHERE created_at < now() - interval '14 days'$$);
COMMIT;
