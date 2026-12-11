-- 2026-12-09 보안 점검 후 적용함 (Supabase에 이미 반영됨, 기록용)
-- 1) 검색 경로 고정
alter function public.apera_phone_digits set search_path = public;
alter function public.apera_phone_fmt set search_path = public;
alter function public.apera_consent_ver set search_path = public;
alter function public.students_consent_guard set search_path = public;

-- 2) 선생님·원장 전용 함수는 로그인한 사용자만 호출
do $$
declare f record;
begin
  for f in
    select p.oid::regprocedure as sig
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.prosecdef
      and p.proname in ('admin_create_academy','admin_open','drill_group_save','drill_schedule_admin','drill_schedule_publish',
        'fee_generate','flash_admin_stats','hw_publish','is_admin','is_member','is_owner','is_teacher','member_add','member_list',
        'member_remove','member_set_me','my_academies','notice_publish','student_activity','student_approve','student_guardian','student_merge')
  loop
    execute format('revoke execute on function %s from public, anon', f.sig);
    execute format('grant execute on function %s to authenticated, service_role', f.sig);
  end loop;
end $$;
