-- 선생님·원장·운영자 2단계 인증을 서버에서도 요구한다.
-- 비밀번호로만 로그인한 상태(aal1)로는 학생 정보를 읽거나 바꿀 수 없다. 학생·학부모 화면은 영향이 없다.
-- 순서: ① 새 index.html 배포 ② 운영자가 앱에서 인증 앱 등록 ③ 이 파일 실행. 먼저 실행하면 등록 화면이 없는 옛 앱에서는 못 들어간다.
-- apera_v2.sql을 다시 실행하면 이 규칙이 풀리므로 이 파일도 다시 실행한다. 다시 실행해도 안전하다.
-- 휴대폰을 잃어버렸을 때: Supabase > Authentication > Users 에서 그 계정의 인증 수단(MFA factor)을 지우면 다시 등록할 수 있다.
begin;

create or replace function public.mfa_ok()
returns boolean language sql stable set search_path = public as $$
 select coalesce(auth.jwt() ->> 'aal', '') = 'aal2';
$$;
revoke all on function public.mfa_ok() from public, anon;
grant execute on function public.mfa_ok() to authenticated;

create or replace function public.is_admin()
returns boolean language sql stable security definer set search_path = public as $$
 select public.mfa_ok() and exists (select 1 from public.platform_admins where user_id = auth.uid());
$$;
create or replace function public.is_member(p_academy uuid)
returns boolean language sql stable security definer set search_path = public as $$
 select public.is_admin() or (public.mfa_ok() and exists (select 1 from public.academy_members where academy_id = p_academy and user_id = auth.uid()));
$$;
create or replace function public.is_owner(p_academy uuid)
returns boolean language sql stable security definer set search_path = public as $$
 select public.is_admin() or (public.mfa_ok() and exists (select 1 from public.academy_members where academy_id = p_academy and user_id = auth.uid() and role = 'owner'));
$$;
create or replace function public.is_teacher()
returns boolean language sql stable security definer set search_path = public as $$
 select public.is_admin() or (public.mfa_ok() and exists (select 1 from public.academy_members where user_id = auth.uid()));
$$;
-- 내 학원 목록에는 학생 입장 코드가 들어 있어서 같이 막는다
create or replace function public.my_academies()
returns jsonb language sql stable security definer set search_path = public as $$
 select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'name', a.name, 'code', a.code, 'active', a.active,
   'role', coalesce(m.role, case when public.is_admin() then 'owner' end), 'member', m.user_id is not null, 'name_me', m.name, 'alias', m.alias) order by a.created), '[]'::jsonb)
 from public.academies a left join public.academy_members m on m.academy_id = a.id and m.user_id = auth.uid()
 where public.mfa_ok() and (m.user_id is not null or public.is_admin());
$$;
-- 구성원 표에서 자기 줄을 직접 읽는 길도 막는다
drop policy if exists "mfa required" on public.academy_members;
create policy "mfa required" on public.academy_members as restrictive for all to authenticated using ((select public.mfa_ok())) with check ((select public.mfa_ok()));

commit;
