-- 자료실: 어느 학생이 어떤 자료를 받았고 열어 봤는지 남긴다. 학생·자료마다 한 줄(처음·마지막 시각과 횟수). 다시 실행해도 안전하다.
-- 표는 직접 읽거나 쓸 수 없고, 아래 두 함수로만 다룬다. 학생이나 자료를 지우면 기록도 함께 지워진다.
create table if not exists public.material_reads (
  material_id uuid not null references public.materials(id) on delete cascade,
  student_id uuid not null references public.students(id) on delete cascade,
  dl_n int not null default 0, dl_first timestamptz, dl_at timestamptz,
  open_n int not null default 0, open_first timestamptz, open_at timestamptz,
  primary key (material_id, student_id)
);
create index if not exists material_reads_student on public.material_reads (student_id);
alter table public.material_reads enable row level security;
revoke all on public.material_reads from public, anon, authenticated;
grant all on public.material_reads to service_role;

-- 학생: 받았을 때('download')와 열었을 때('open'). 자기 학원·학년 자료만 남는다.
create or replace function public.material_read(p_token uuid, p_material uuid, p_how text)
returns void language plpgsql security definer set search_path = public as $$
declare s public.students;
begin
  if p_how is null or p_how not in ('download', 'open') then raise exception 'bad_how'; end if;
  select st.* into s from public.drill_student_sessions x join public.students st on st.id = x.student_id
   where x.token = p_token and x.expires_at > now() and st.approved;
  if s.id is null then raise exception 'session_expired'; end if;
  if not exists (select 1 from public.materials m where m.id = p_material and m.academy_id = s.academy_id and s.grade = any (m.grades)) then raise exception 'no_material'; end if;
  if p_how = 'download' then
    insert into public.material_reads as r (material_id, student_id, dl_n, dl_first, dl_at) values (p_material, s.id, 1, now(), now())
    on conflict (material_id, student_id) do update set dl_n = r.dl_n + 1, dl_first = coalesce(r.dl_first, now()), dl_at = now();
  else
    insert into public.material_reads as r (material_id, student_id, open_n, open_first, open_at) values (p_material, s.id, 1, now(), now())
    on conflict (material_id, student_id) do update set open_n = r.open_n + 1, open_first = coalesce(r.open_first, now()), open_at = now();
  end if;
end $$;
revoke all on function public.material_read(uuid, uuid, text) from public;
grant execute on function public.material_read(uuid, uuid, text) to anon, authenticated, service_role;

-- 선생님: 우리 학원 자료의 기록 전부
create or replace function public.material_reads_list(p_academy uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if public.is_member(p_academy) is not true then raise exception 'not_teacher'; end if;
  return coalesce((select jsonb_agg(to_jsonb(r) order by greatest(r.dl_at, r.open_at) desc)
    from public.material_reads r join public.materials m on m.id = r.material_id where m.academy_id = p_academy), '[]'::jsonb);
end $$;
revoke all on function public.material_reads_list(uuid) from public, anon;
grant execute on function public.material_reads_list(uuid) to authenticated, service_role;
