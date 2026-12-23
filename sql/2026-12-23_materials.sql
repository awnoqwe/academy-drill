-- 자료실: 선생님이 PDF나 영상 링크를 올리고, 고른 학년의 학생만 받아 본다. 다시 실행해도 안전.
-- 파일은 비공개 버킷(materials)에 '학원id/파일id.pdf'로 저장. 학생은 drill-materials 함수가 주는 임시 링크로만 연다.
create table if not exists public.materials (
  id uuid primary key default gen_random_uuid(),
  academy_id uuid not null references public.academies(id) on delete cascade,
  kind text not null check (kind in ('file','link')),
  title text not null check (char_length(btrim(title)) between 1 and 100),
  memo text not null default '' check (char_length(memo) <= 500),
  url text check (url is null or (url ~* '^https?://[^[:space:]]+$' and char_length(url) <= 1000)),
  path text unique,
  file_name text check (file_name is null or char_length(file_name) <= 200),
  size bigint check (size is null or size >= 0),
  grades text[] not null check (cardinality(grades) between 1 and 6 and grades <@ array['중1','중2','중3','고1','고2','고3']),
  created timestamptz not null default now(),
  created_by uuid default auth.uid(),
  constraint materials_body check (
    (kind = 'link' and url is not null and path is null)
    or (kind = 'file' and url is null and path ~ ('^' || academy_id::text || '/[0-9a-f-]{36}\.pdf$')))
);
create index if not exists materials_academy on public.materials (academy_id, created desc);
alter table public.materials enable row level security;
revoke all on public.materials from anon, authenticated;
grant select, insert, update, delete on public.materials to authenticated;
grant all on public.materials to service_role;
drop policy if exists "academy member" on public.materials;
create policy "academy member" on public.materials for all to authenticated
  using (public.is_member(academy_id)) with check (public.is_member(academy_id));

-- PDF만, 한 개에 20MB까지
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('materials', 'materials', false, 20971520, array['application/pdf'])
on conflict (id) do update set public = excluded.public, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

-- 저장 용량(모든 학원·모든 버킷 합계). 무료 요금제 한도는 1GB
create or replace function public.storage_used(p_academy uuid)
returns bigint language plpgsql stable security definer set search_path to 'public', 'storage' as $function$
begin
  if not public.is_member(p_academy) then raise exception 'not_teacher'; end if;
  return (select coalesce(sum((metadata->>'size')::bigint), 0) from storage.objects);
end $function$;
revoke all on function public.storage_used(uuid) from public, anon;
grant execute on function public.storage_used(uuid) to authenticated, service_role;

-- 이 파일 이름을 만질 수 있는 선생님인지
create or replace function public.material_member(p_name text)
returns boolean language plpgsql stable security definer set search_path to 'public' as $function$
begin
  if p_name !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.pdf$' then return false; end if;
  return public.is_member(split_part(p_name, '/', 1)::uuid);
end $function$;
revoke all on function public.material_member(text) from public, anon;
grant execute on function public.material_member(text) to authenticated, service_role;

-- 올리기: 전체 용량이 950MB를 넘으면 막는다
create or replace function public.material_upload_ok(p_name text)
returns boolean language plpgsql stable security definer set search_path to 'public', 'storage' as $function$
begin
  if not public.material_member(p_name) then return false; end if;
  return (select coalesce(sum((metadata->>'size')::bigint), 0) from storage.objects) < 950 * 1048576::bigint;
end $function$;
revoke all on function public.material_upload_ok(text) from public, anon;
grant execute on function public.material_upload_ok(text) to authenticated, service_role;

drop policy if exists "material teacher upload" on storage.objects;
create policy "material teacher upload" on storage.objects for insert to authenticated
  with check (bucket_id = 'materials' and public.material_upload_ok(name));
drop policy if exists "material teacher read" on storage.objects;
create policy "material teacher read" on storage.objects for select to authenticated
  using (bucket_id = 'materials' and public.material_member(name));
drop policy if exists "material teacher delete" on storage.objects;
create policy "material teacher delete" on storage.objects for delete to authenticated
  using (bucket_id = 'materials' and public.material_member(name));
