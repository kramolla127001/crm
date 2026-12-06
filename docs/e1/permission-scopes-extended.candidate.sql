-- E1.1 EXTENDED SCOPE CANDIDATE. Apply only after permission-core.candidate.sql
-- in a disposable test DB. No cloud migration, grants or backfill.
BEGIN;
CREATE TABLE private.e1_departments (
 id uuid PRIMARY KEY, name text NOT NULL CHECK (btrim(name)<>''), active boolean NOT NULL DEFAULT true
);
CREATE TABLE private.e1_teams (
 id uuid PRIMARY KEY, department_id uuid NOT NULL REFERENCES private.e1_departments(id),
 name text NOT NULL CHECK (btrim(name)<>''), active boolean NOT NULL DEFAULT true,
 UNIQUE(id,department_id)
);
CREATE TABLE private.e1_department_members (
 department_id uuid NOT NULL REFERENCES private.e1_departments(id),
 user_id uuid NOT NULL REFERENCES public.profiles(id),
 active boolean NOT NULL DEFAULT true, PRIMARY KEY(department_id,user_id)
);
CREATE TABLE private.e1_team_members (
 team_id uuid NOT NULL REFERENCES private.e1_teams(id),
 user_id uuid NOT NULL REFERENCES public.profiles(id),
 active boolean NOT NULL DEFAULT true, PRIMARY KEY(team_id,user_id)
);
-- Stable process identities, NOT board identities or workflow versions.
-- E1.2/E2 must adopt these identities or migrate to the canonical process
-- registry before rollout. No duplicate permanent process catalog.
CREATE TABLE private.e1_processes (
 id uuid PRIMARY KEY, name text NOT NULL CHECK (btrim(name)<>''), active boolean NOT NULL DEFAULT true
);
-- Exactly one current organizational/process context per canonical task.
-- No context is inferred from initiator, assignee, role or board membership.
CREATE TABLE private.e1_task_context (
 task_id uuid PRIMARY KEY REFERENCES public.tasks(id) ON DELETE CASCADE,
 department_id uuid REFERENCES private.e1_departments(id),
 team_id uuid,
 process_id uuid REFERENCES private.e1_processes(id),
 CHECK (team_id IS NULL OR department_id IS NOT NULL),
 FOREIGN KEY(team_id,department_id) REFERENCES private.e1_teams(id,department_id)
);
ALTER TABLE private.e1_task_permission_scopes
 DROP CONSTRAINT e1_task_permission_scopes_scope_check;
ALTER TABLE private.e1_task_permission_scopes
 ADD CONSTRAINT e1_task_permission_scopes_scope_check
 CHECK (scope IN ('created','assigned','team','department','process','all'));
-- A process scope never means every process. Explicit selected process IDs
-- belong to one role and one permission. Deleting its grant cascades safely.
CREATE TABLE private.e1_task_permission_processes (
 role_slug text NOT NULL,
 permission_key text NOT NULL,
 scope text NOT NULL DEFAULT 'process' CHECK(scope='process'),
 process_id uuid NOT NULL REFERENCES private.e1_processes(id),
 PRIMARY KEY(role_slug,permission_key,process_id),
 FOREIGN KEY(role_slug,permission_key,scope)
   REFERENCES private.e1_task_permission_scopes(role_slug,permission_key,scope) ON DELETE CASCADE
);
ALTER TABLE private.e1_departments ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.e1_teams ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.e1_department_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.e1_team_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.e1_processes ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.e1_task_context ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.e1_task_permission_processes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE private.e1_departments,private.e1_teams,
 private.e1_department_members,private.e1_team_members,private.e1_processes,
 private.e1_task_context,private.e1_task_permission_processes
 FROM PUBLIC,anon,authenticated,service_role;

-- Scopes within one operation are an OR. Team membership does not
-- implicitly grant department access. No user-supplied scope or context.
-- This is an internal check, never sufficient on its own for mutation.
CREATE OR REPLACE FUNCTION private.e1_has_task_permission(p_token text,p_key text,p_task uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=''
AS $e1$
 SELECT EXISTS (
   SELECT 1
   FROM public.profiles p
   JOIN public.app_roles r ON r.slug=p.role AND r.active
   JOIN public.app_role_permissions rp ON rp.role_slug=r.slug
   JOIN public.app_permissions perm ON perm.key=rp.permission_key
   JOIN private.e1_task_permission_scopes s
     ON s.role_slug=rp.role_slug AND s.permission_key=rp.permission_key
   JOIN public.tasks t ON t.id=p_task
   LEFT JOIN private.e1_task_context c ON c.task_id=t.id
   WHERE p.id=private.local_actor(p_token) AND p.active AND perm.key=p_key
   AND (
     s.scope='all'
     OR (s.scope='created' AND t.created_by=p.id)
     OR (s.scope='assigned' AND p.id IN
       (t.manager_id,t.secondary_manager_id,t.creator_id,t.stylist_id,t.designer_id))
     OR (s.scope='team' AND EXISTS (
       SELECT 1 FROM private.e1_team_members m
       JOIN private.e1_teams tm ON tm.id=m.team_id AND tm.active
       JOIN private.e1_departments d ON d.id=tm.department_id AND d.active
       WHERE m.team_id=c.team_id AND m.user_id=p.id AND m.active
     ))
     OR (s.scope='department' AND EXISTS (
       SELECT 1 FROM private.e1_department_members m
       JOIN private.e1_departments d ON d.id=m.department_id AND d.active
       WHERE m.department_id=c.department_id AND m.user_id=p.id AND m.active
     ))
     OR (s.scope='process' AND EXISTS (
       SELECT 1 FROM private.e1_task_permission_processes g
       JOIN private.e1_processes pr ON pr.id=g.process_id AND pr.active
       WHERE g.role_slug=rp.role_slug AND g.permission_key=rp.permission_key
         AND g.process_id=c.process_id
     ))
   )
 );
$e1$;
REVOKE ALL ON FUNCTION private.e1_has_task_permission(text,text,uuid)
 FROM PUBLIC,anon,authenticated,service_role;
COMMIT;
