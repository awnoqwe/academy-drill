-- '내 일정'의 보충에 연결한 학생이 자기 보충만 읽는다. 2026-12-27_my_blocks.sql 다음에 실행하고, 그다음 앱을 배포한다. 다시 실행해도 안전하다.
-- 학생에게 가는 것: 과목·장소·안내·날짜·시간. 가지 않는 것: 선생님이 적은 이름, 메모, 다른 학생의 보충, 정규 수업.
begin;

create index if not exists my_blocks_sid on public.my_blocks ((v ->> 'sid')) where coalesce(v ->> 'sid', '') <> '';

create or replace function public.my_lessons_student(p_token uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare st public.students; since text := to_char(current_date - 1, 'YYYY-MM-DD');
begin
 select s.* into st from public.drill_student_sessions x join public.students s on s.id = x.student_id where x.token = p_token and x.expires_at > now();
 if st.id is null then raise exception 'session_expired'; end if;
 return coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 's', b.v -> 's', 'w', b.v -> 'w', 'p', b.v -> 'p', 'd', b.v -> 'd', 't', b.v -> 't',
    'len', b.v -> 'len', 'r', b.v -> 'r', 'u', b.v -> 'u', 'x', b.v -> 'x'))
  from public.my_blocks b
  where b.v ->> 'sid' = st.id::text and coalesce(b.v ->> 'sid', '') <> '' and coalesce(b.v ->> 'k', '0') = '0' and st.approved
   -- 그 학생의 학원 선생님(또는 운영자)이 만든 일정만
   and (exists (select 1 from public.academy_members m where m.academy_id = st.academy_id and m.user_id = b.user_id)
     or exists (select 1 from public.platform_admins a where a.user_id = b.user_id))
   and case when b.v ->> 'r' = 'true' then coalesce(b.v ->> 'u', '') = '' or b.v ->> 'u' >= since else b.v ->> 'd' >= since end), '[]'::jsonb);
end $$;
revoke all on function public.my_lessons_student(uuid) from public;
grant execute on function public.my_lessons_student(uuid) to anon, authenticated;

commit;
