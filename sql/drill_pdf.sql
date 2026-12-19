-- PDF → 드릴 문제(AI) 하루 사용 횟수 (2026-12-19)
-- 서버 함수 drill-pdf가 학원별로 하루에 몇 번 만들었는지 센다(요금 폭탄 방지). 다시 실행해도 안전하다.
-- 서버 함수만 서비스 키로 읽고 쓴다. 앱(학생·선생님)에서는 읽을 수도 쓸 수도 없다.
create table if not exists public.drill_ai_usage (
 academy_id uuid not null references public.academies on delete cascade,
 day date not null,
 n int not null default 0,
 primary key (academy_id, day)
);
alter table public.drill_ai_usage enable row level security;
revoke all on public.drill_ai_usage from anon, authenticated;
