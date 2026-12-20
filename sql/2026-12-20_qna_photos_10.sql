-- Q&A 사진: 질문 하나에 2장 → 10장. 하루 파일 한도도 40개 → 200개
-- (사진 한 장이 원본·미리보기 파일 두 개라서, 하루 질문 10개 × 사진 10장 × 2)
create or replace function public.qna_post(p_code text, p_student uuid, p_body text, p_card text, p_photos text[] default '{}'::text[])
returns void language plpgsql security definer set search_path to 'public' as $function$
declare aid uuid := public.academy_by_code(p_code); ph text[] := coalesce(p_photos, '{}'); p text;
begin
  if aid is null then raise exception 'bad_code'; end if;
  if not exists (select 1 from public.students where id = p_student and academy_id = aid and approved) then raise exception 'no_student'; end if;
  if (select count(*) from public.questions where student_id = p_student and created_at > now() - interval '1 day') >= 10 then raise exception 'too_many'; end if;
  if coalesce(array_length(ph, 1), 0) > 10 then raise exception 'too_many_photos'; end if;
  if coalesce(array_length(ph, 1), 0) = 0 and char_length(btrim(coalesce(p_body, ''))) < 2 then raise exception 'empty'; end if;
  foreach p in array ph loop
    if p !~ ('^' || aid::text || '/' || p_student::text || '/[0-9a-f-]{36}\.jpg$')
       or not exists (select 1 from storage.objects where bucket_id = 'qna-photos' and name = p) then
      raise exception 'bad_photo';
    end if;
  end loop;
  insert into public.questions (academy_id, student_id, card_id, body, photos)
  values (aid, p_student, (select id from public.cards where id = p_card and academy_id = aid), btrim(coalesce(p_body, '')), ph);
end $function$;

create or replace function public.qna_photo_ok(p_name text)
returns boolean language plpgsql stable security definer set search_path to 'public', 'storage' as $function$
declare parts text[] := string_to_array(p_name, '/'); aid uuid; sid uuid;
begin
  if coalesce(array_length(parts, 1), 0) <> 3 then return false; end if;
  if parts[3] !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}(-t)?\.jpg$' then return false; end if;
  begin aid := parts[1]::uuid; sid := parts[2]::uuid; exception when others then return false; end;
  if not exists (select 1 from public.students where id = sid and academy_id = aid and approved) then return false; end if;
  if (select count(*) from storage.objects where bucket_id = 'qna-photos'
      and name like parts[1] || '/' || parts[2] || '/%' and created_at > now() - interval '1 day') >= 200 then return false; end if;
  return true;
end $function$;
