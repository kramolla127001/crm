-- This address column was populated only from the removed edge proxy header.
-- No active functions or clients use it. Keep HMAC source/login audit columns.
ALTER TABLE private.auth_login_events DROP COLUMN IF EXISTS client_ip;
