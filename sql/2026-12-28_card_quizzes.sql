-- 카드 쪽지 시험: 선생님이 보내면 학생 앱에서 바로 푼다. 다시 실행해도 안전하다.
-- 문제는 보낼 때 그대로 저장해 두고, 정답은 학생이 제출한 뒤에만 알려 준다. 채점은 서버가 한다.
create table if not exists public.card_quizzes (
  id uuid primary key default gen_random_uuid(),
  academy_id uuid not null references public.academies(id) on delete cascade,
  student_id uuid not null references public.students(id) on delete cascade,
  src text not null check (src in ('known', 'fast')),
  items jsonb not null,            -- [{front, opts:[…], ans:번호}]
  created_at timestamptz not null default now(), created_by uuid default auth.uid(),
  started_at timestamptz, done_at timestamptz,
  picks jsonb, score int
);
create index if not exists card_quizzes_student on public.card_quizzes (student_id, created_at desc);
create index if not exists card_quizzes_academy on public.card_quizzes (academy_id);
-- 안 푼 시험은 학생마다 하나만
create unique index if not exists card_quizzes_open on public.card_quizzes (student_id) where done_at is null;
alter table public.card_quizzes enable row level security;
revoke all on public.card_quizzes from public, anon, authenticated;
grant all on public.card_quizzes to service_role;

-- 선생님: 보내기
create or replace function public.card_quiz_send(p_student uuid, p_src text, p_items jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare s public.students; q uuid;
begin
  select * into s from public.students where id = p_student and approved;
  if s.id is null or public.is_member(s.academy_id) is not true then raise exception 'not_teacher'; end if;
  if p_src is null or p_src not in ('known', 'fast') then raise exception 'bad_quiz'; end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' or length(p_items::text) > 200000 then raise exception 'bad_quiz'; end if;
  if jsonb_array_length(p_items) not between 1 and 20 then raise exception 'bad_quiz'; end if;
  if exists (select 1 from jsonb_array_elements(p_items) x where case
      when jsonb_typeof(x->'front') is distinct from 'string' or jsonb_typeof(x->'opts') is distinct from 'array' or coalesce(x->>'ans', '') !~ '^[0-3]$' then true
      else jsonb_array_length(x->'opts') not between 2 and 4 or (x->>'ans')::int >= jsonb_array_length(x->'opts') end) then raise exception 'bad_quiz'; end if;
  begin
    insert into public.card_quizzes (academy_id, student_id, src, items) values (s.academy_id, s.id, p_src, p_items) returning id into q;
  exception when unique_violation then raise exception 'quiz_open'; end;
  return q;
end $$;

-- 선생님: 이 학생의 최근 시험 10개
create or replace function public.card_quiz_list(p_student uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not exists (select 1 from public.students s where s.id = p_student and public.is_member(s.academy_id)) then raise exception 'not_teacher'; end if;
  return coalesce((select jsonb_agg(to_jsonb(q) - 'academy_id' - 'created_by' order by q.created_at desc)
    from (select * from public.card_quizzes where student_id = p_student order by created_at desc limit 10) q), '[]'::jsonb);
end $$;

-- 선생님: 아직 안 푼 시험 취소
create or replace function public.card_quiz_cancel(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from public.card_quizzes q where q.id = p_id and public.is_member(q.academy_id)) then raise exception 'not_teacher'; end if;
  delete from public.card_quizzes where id = p_id and done_at is null;
end $$;

-- 학생: 받은 시험(정답은 빼고). 시작할 때 p_start를 true로 부르면 시작 시각을 남긴다.
create or replace function public.card_quiz_mine(p_token uuid, p_start boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare sid uuid; q public.card_quizzes;
begin
  select x.student_id into sid from public.drill_student_sessions x join public.students st on st.id = x.student_id where x.token = p_token and x.expires_at > now() and st.approved;
  if sid is null then raise exception 'session_expired'; end if;
  if p_start then update public.card_quizzes set started_at = coalesce(started_at, now()) where student_id = sid and done_at is null; end if;
  select * into q from public.card_quizzes where student_id = sid and done_at is null;
  if q.id is null then return null; end if;
  return jsonb_build_object('id', q.id, 'items', (select jsonb_agg(jsonb_build_object('front', x->'front', 'opts', x->'opts') order by n) from jsonb_array_elements(q.items) with ordinality t(x, n)));
end $$;

-- 학생: 제출. 두 번 눌러도 처음 낸 답으로 채점한 결과를 돌려준다.
create or replace function public.card_quiz_submit(p_token uuid, p_id uuid, p_picks jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare sid uuid; q public.card_quizzes; n int;
begin
  select x.student_id into sid from public.drill_student_sessions x join public.students st on st.id = x.student_id where x.token = p_token and x.expires_at > now() and st.approved;
  if sid is null then raise exception 'session_expired'; end if;
  select * into q from public.card_quizzes where id = p_id and student_id = sid for update;
  if q.id is null then raise exception 'no_quiz'; end if;
  n := jsonb_array_length(q.items);
  if q.done_at is null then
    if p_picks is null or jsonb_typeof(p_picks) <> 'array' then raise exception 'bad_picks'; end if;
    if jsonb_array_length(p_picks) <> n or exists (select 1 from jsonb_array_elements_text(p_picks) v where coalesce(v, '') !~ '^[0-3]$') then raise exception 'bad_picks'; end if;
    update public.card_quizzes set picks = p_picks, done_at = now(), started_at = coalesce(started_at, now()),
      score = (select count(*) from generate_series(0, n - 1) i where (p_picks->>i)::int = (q.items->i->>'ans')::int)
     where id = q.id returning * into q;
  end if;
  return jsonb_build_object('score', q.score, 'n', n, 'picks', q.picks, 'ans', (select jsonb_agg((x->>'ans')::int order by k) from jsonb_array_elements(q.items) with ordinality t(x, k)));
end $$;

revoke all on function public.card_quiz_send(uuid, text, jsonb), public.card_quiz_list(uuid), public.card_quiz_cancel(uuid) from public, anon;
grant execute on function public.card_quiz_send(uuid, text, jsonb), public.card_quiz_list(uuid), public.card_quiz_cancel(uuid) to authenticated, service_role;
revoke all on function public.card_quiz_mine(uuid, boolean), public.card_quiz_submit(uuid, uuid, jsonb) from public;
grant execute on function public.card_quiz_mine(uuid, boolean), public.card_quiz_submit(uuid, uuid, jsonb) to anon, authenticated, service_role;
