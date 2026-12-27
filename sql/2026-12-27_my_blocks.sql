-- '내 일정' 화면의 일정. 원장·다른 선생님·운영자도 볼 수 없고, 만든 본인만 읽고 쓴다.
-- 순서: 이 파일을 먼저 실행한 뒤 새 index.html·planner.html을 배포한다. 다시 실행해도 안전하다.
begin;

create table if not exists public.my_blocks (
 user_id uuid not null default auth.uid() references auth.users on delete cascade,
 id text not null check (id ~ '^[A-Za-z0-9_-]{1,40}$'),
 v jsonb not null check (jsonb_typeof(v) = 'object' and octet_length(v::text) <= 20000),
 primary key (user_id, id));
alter table public.my_blocks enable row level security;
revoke all on public.my_blocks from public, anon, authenticated;
grant select, insert, update, delete on public.my_blocks to authenticated;

-- is_teacher(): 학원 구성원이거나 운영자이면서 2단계 인증까지 마친 계정
drop policy if exists "own blocks" on public.my_blocks;
create policy "own blocks" on public.my_blocks for all to authenticated
 using (user_id = (select auth.uid()) and (select public.is_teacher()))
 with check (user_id = (select auth.uid()) and (select public.is_teacher()));

commit;
