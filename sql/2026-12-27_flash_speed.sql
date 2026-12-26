-- 아페라: 카드 속도 개선 (2026-12-27). 저장된 자료와 권한 규칙(RLS)은 바꾸지 않는다. 다시 실행해도 안전하다.

-- 1) 카드·덱을 지울 때 학생 기록을 처음부터 끝까지 훑지 않게 한다
create index if not exists flash_cards_deck on public.flash_cards(deck_id);
create index if not exists flash_states_card on public.flash_states(card_id);
create index if not exists flash_logs_card on public.flash_logs(card_id);

-- 2) 선생님 통계: 학생마다 열 번 넘게 세던 것을 한 번에 센다. 권한 확인과 나오는 값은 예전과 같다.
create or replace function public.flash_admin_stats(p_academy uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare d0 timestamptz := ((now() at time zone 'Asia/Seoul')::date)::timestamp at time zone 'Asia/Seoul'; d30 timestamptz := now() - interval '30 days';
begin
 if public.is_member(p_academy) is not true then raise exception 'not_teacher'; end if;
 return jsonb_build_object(
  'students', coalesce((
   with st as materialized (select id, grade, academy_id from public.students where academy_id = p_academy),
   dn as materialized (select d.id, d.grades, count(c.id) n from public.flash_decks d left join public.flash_cards c on c.deck_id = d.id where d.academy_id = p_academy group by d.id),
   fs as (select s.id sid, count(*) started,
      count(*) filter (where z.g and f.due <= now()) due,
      count(*) filter (where z.g and z.a) seen,
      count(*) filter (where z.g and z.a and f.queue <> 'review') learn,
      count(*) filter (where z.g and z.a and f.queue = 'review' and f.ivl < 21) young,
      count(*) filter (where z.g and z.a and f.queue = 'review' and f.ivl >= 21) mature
     from st s join public.flash_states f on f.student_id = s.id join public.flash_cards c on c.id = f.card_id join public.flash_decks d on d.id = c.deck_id
     cross join lateral (select s.grade = any (d.grades) g, d.academy_id = s.academy_id a) z group by s.id),
   lg as (select l.student_id sid, max(l.reviewed_at) last,
      count(*) filter (where l.reviewed_at >= d0) today,
      count(*) filter (where l.reviewed_at >= d0 and l.kind = 'new') today_new,
      count(*) filter (where l.reviewed_at > d30) r30,
      count(*) filter (where l.reviewed_at > d30 and l.kind = 'review') v30,
      count(*) filter (where l.reviewed_at > d30 and l.kind = 'review' and l.rating > 1) k30
     from public.flash_logs l join st on st.id = l.student_id group by 1)
   select jsonb_object_agg(s.id, jsonb_build_object('due', coalesce(fs.due, 0), 'started', coalesce(fs.started, 0),
     'assigned', coalesce((select sum(dn.n)::bigint from dn where s.grade = any (dn.grades)), 0),
     'seen', coalesce(fs.seen, 0), 'learn', coalesce(fs.learn, 0), 'young', coalesce(fs.young, 0), 'mature', coalesce(fs.mature, 0),
     'today', coalesce(lg.today, 0), 'today_new', coalesce(lg.today_new, 0),
     'reviews30', coalesce(lg.r30, 0), 'review30', coalesce(lg.v30, 0), 'kept30', coalesce(lg.k30, 0), 'last', lg.last))
   from st s left join fs on fs.sid = s.id left join lg on lg.sid = s.id), '{}'::jsonb),
  'cards', coalesce((select jsonb_agg(jsonb_build_object('card_id', x.card_id, 'n', x.n, 'again', x.again) order by x.again::float / x.n desc)
   from (select l.card_id, count(*) n, count(*) filter (where l.rating = 1) again from public.flash_logs l join public.flash_cards c on c.id = l.card_id
         where c.academy_id = p_academy and l.reviewed_at > d30 group by l.card_id having count(*) >= 3) x), '[]'::jsonb));
end $$;
