# CRM — E0: проверка локального восстановления

Дата: 07.12.2026. Только локальная среда, без платных ресурсов. Этот документ не подтверждает уже выполненный restore.

## Решения владельца
- GitHub Private/Free: серверная защита веток отсутствует, риск принят. Владелец единственный.
- Не включать роли Preview, не копировать рабочие аккаунты/пароли/сессии. Синтетические данные только в Preview и локальной среде.
- Владелец подтвердил соответствие URL Vercel и Supabase. Проверка сетевых запросов отдельно.
- Docker установлен на компьютере владельца. Третья облачная база не создаётся.
- Production и preview не менять напрямую. Только работа в work/e0-stabilization и PR.

## 1. Независимая копия Git (Windows PowerShell)

В новом каталоге, не внутри существующего CRM. Git должен быть авторизован в GitHub через Credential Manager; PAT не вставлять в URL.

```powershell
git --version
docker info --format '{{.ServerVersion}}'
git clone --mirror https://github.com/kramolla127001/crm.git crm-e0-mirror.git
git -C crm-e0-mirror.git show-ref --heads
git -C crm-e0-mirror.git fsck --full
git -C crm-e0-mirror.git bundle create ../crm-e0-20261207.bundle --all
git -C crm-e0-mirror.git bundle verify ../crm-e0-20261207.bundle
```

Сохранить mirror/bundle в отдельном защищённом месте вне GitHub. Не отправлять его в публичные сервисы. Резервный SHA preview: b97fd3fc01aedddc432de13987d82bf861fa0b05. Проверить наличие refs/heads/main, refs/heads/preview, refs/heads/backup/preview-e0-20261207. Git bundle не содержит базу данных и Storage.

## 2. Проверка миграций с нуля в новом клоне

```powershell
git clone --branch work/e0-stabilization https://github.com/kramolla127001/crm.git crm-e0-restore
Set-Location crm-e0-restore
git rev-parse HEAD
git status --short
node --version
npx supabase --version
npx supabase start --help
npx supabase db reset --help
```

Если CLI установлен отдельно, можно заменить npx supabase на supabase. Не выполнять supabase link. Откройте supabase/config.toml и только в этом локальном клоне замените project_id = "crm" на project_id = "crm-e0-restore". Не коммитить это изменение. Проверьте, нет ли конфликтов портов с существующим локальным Supabase (docker ps). При конфликте остановитесь, не удаляйте чужие контейнеры или тома. Запишите версию CLI и SHA. Убедитесь, что используемая версия PostgreSQL совместима с облачной PG17; при необходимости задайте db.major_version = 17 в локальном конфиге согласно документации CLI.

```powershell
npx supabase start
# Только если start прошёл, это новый одноразовый локальный проект
npx supabase db reset --local
npx supabase migration list --local
```

Если первая миграция завершилась ошибкой, остановитесь, запишите имя SQL-файла, SQLSTATE и сообщение, не пытайтесь пропускать миграции. Не выполнять db reset --linked, db reset --db-url, db push, migration repair или restore в облаке. Вывод supabase status/start может содержать ключи: не отправляйте его целиком. Используйте локальный Studio, адрес из вывода start, и выполните SELECT ниже.

```sql
select schemaname, count(*) as tables,
       count(*) filter (where not rowsecurity) as rls_disabled
from pg_tables where schemaname in ('public','private')
group by schemaname order by schemaname;

select count(*) as policies
from pg_policies where schemaname in ('public','private','storage');

select n.nspname, count(*) as functions
from pg_proc p join pg_namespace n on n.oid=p.pronamespace
where n.nspname in ('public','private') and p.prokind='f'
group by n.nspname order by n.nspname;

select schemaname,tablename,policyname
from pg_policies where schemaname in ('public','private','storage')
order by 1,2,3;

select slug,active from public.app_roles order by slug;
select count(*) as permissions from public.app_permissions;
select count(*) as role_grants from public.app_role_permissions;
select id,public from storage.buckets order by id;
```

Cloud Preview baseline: 25 public / 10 private tables, no disabled RLS, 20 policies, 87 public/private functions (excluding extension functions in earlier comparison), 20 user-defined triggers; private pilot boards and catalog_categories are intentional. Compare actual schema, grants, functions, constraints, indices and buckets; local seed rows need not equal cloud and must not be copied blindly. Different migration version IDs in cloud require review; never fix history based on names alone.

## 3. Read-only backup of actual cloud schema/data (separate from replay)

Use the official Supabase backup/restore guide https://supabase.com/docs/guides/platform/backups and https://supabase.com/docs/guides/platform/migrating-within-supabase/backup-restore. A migration replay is not a cloud backup. On your computer, use the Preview dashboard Connect connection details and a secure local password prompt. Check the CLI help for db dump before running a dump. Keep dumps encrypted and outside the checkout; never include connection strings, sessions, tokens or passwords in PR, chat, logs or screenshots. Do not copy production credentials or data into Preview. A full backup must separately account for roles, schema, data, Storage objects/metadata, Edge Functions, config, cron jobs and secrets; this project uses custom local user sessions. Do not attempt to restore over an active local project or cloud project. First verify migration replay and agree how to handle data snapshots.

## 4. Report to return
Only non-secret results:
- git bundle verify: pass/fail
- Docker and Supabase CLI versions; Git SHA
- supabase start and db reset --local: pass/fail
- migration list --local or first failure filename, SQLSTATE and redacted error
- counts and RLS results from the SELECTs
- optional: whether browser Network /crm-gateway host in actual preview and production is correct (hostname only)

No credentials required in chat. Do not start E1 until blocking E0 acceptance items are resolved or explicitly accepted.
