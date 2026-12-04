-- Baseline rights of system roles: user may freely edit them later in CRM.
-- Pending remains without rights, Superuser retains built-in bypass.
insert into public.app_permissions(key,label,group_name)
values ('tasks.view_queue','Просматривать свободные заявки своего этапа','Заявки · Просмотр')
on conflict(key) do update set label=excluded.label,group_name=excluded.group_name;

-- Restrict specialist visibility and prevent a sales manager's field grants
-- from accidentally applying to other visible tasks.
delete from public.app_role_permissions
where (role_slug in ('creator','stylist') and permission_key='tasks.view_all')
   or (role_slug='sales_manager' and permission_key in
      ('tasks.edit_article','tasks.edit_description','tasks.edit_priority','tasks.edit_product_url'));

insert into public.app_role_permissions(role_slug,permission_key) values
('creator','tasks.view_own'),
('creator','tasks.view_queue'),
('creator','staff.view'),
('creator','categories.view'),
('stylist','tasks.view_own'),
('stylist','tasks.view_queue'),
('designer','tasks.view_own'),
('production_head','design.claim'),
('production_head','styling.claim'),
('production_head','styling.review'),
('production_head','tasks.view_queue'),
('sales_head','comments.view'),
('sales_head','comments.write'),
('sales_head','history.view'),
('sales_head','review.view'),
('sales_manager','comments.view'),
('sales_manager','comments.write'),
('sales_manager','history.view'),
('sales_manager','review.view'),
('creator','profile.edit_self'),
('creator','profile.change_password'),
('stylist','profile.edit_self'),
('stylist','profile.change_password'),
('designer','profile.edit_self'),
('designer','profile.change_password'),
('production_head','profile.edit_self'),
('production_head','profile.change_password'),
('sales_head','profile.edit_self'),
('sales_head','profile.change_password'),
('sales_manager','profile.edit_self'),
('sales_manager','profile.change_password'),
('technical_specialist','profile.edit_self'),
('technical_specialist','profile.change_password')
on conflict do nothing;

update public.app_roles set kanban_columns=ARRAY['to_do','stylist','in_progress','review','rework','ready','testing','design','design_review','design_rework','completed','cancelled']::text[] where slug='sales_manager' and is_system;
update public.app_roles set kanban_columns=ARRAY['stylist','in_progress','review','rework','ready']::text[] where slug='stylist' and is_system;
update public.app_roles set kanban_columns=ARRAY['ready','design','design_review','design_rework','completed']::text[] where slug='designer' and is_system;
