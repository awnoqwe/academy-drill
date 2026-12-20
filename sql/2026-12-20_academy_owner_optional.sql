-- 새 학원 만들기: 원장 이메일 없이도 만들 수 있게 (권한은 그대로 유지된다)
create or replace function public.admin_create_academy(p_name text, p_code text, p_owner_email text)
returns uuid language plpgsql security definer set search_path = public, auth as $$
declare aid uuid; uid uuid;
begin
 if not public.is_admin() then raise exception 'not_admin'; end if;
 -- 원장 이메일은 선택. 비우면 원장 없이 만들고, 나중에 계정 탭(member_add)에서 추가한다
 if btrim(coalesce(p_owner_email,'')) <> '' then
  select id into uid from auth.users where lower(email) = lower(btrim(p_owner_email));
  if uid is null then raise exception 'no_user'; end if;
 end if;
 insert into public.academies (name, code) values (btrim(p_name), btrim(p_code)) returning id into aid;
 if uid is not null then insert into public.academy_members (academy_id, user_id, role) values (aid, uid, 'owner'); end if;
 return aid;
end $$;
