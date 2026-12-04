-- Supabase Cron invokes the separately authenticated retention worker daily at 03:17 UTC.
-- No credential value is embedded in the job or in this migration. Vault
-- decrypts the token at execution time; Edge verifies it via service-only RPC.
create extension if not exists pg_cron with schema pg_catalog;
create extension if not exists pg_net;
grant usage on schema cron to postgres;
grant all privileges on all tables in schema cron to postgres;

select cron.schedule(
 'crm-photo-retention-daily',
 '17 3 * * *',
 $retention_job$
  select net.http_post(
   url := 'https://oyrpoxnmprwomcbkjgfv.supabase.co/functions/v1/crm-photo-retention',
   headers := jsonb_build_object(
    'Content-Type','application/json',
    'x-crm-retention-key',
    (select decrypted_secret from vault.decrypted_secrets
      where name='crm_photo_retention_cron')
   ),
   body := '{"from":"cron"}'::jsonb,
   timeout_milliseconds := 15000
  ) as request_id;
 $retention_job$
);
