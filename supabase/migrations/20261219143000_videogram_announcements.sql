begin;
create table if not exists public.videogram_announcements (
  id uuid primary key default gen_random_uuid(),
  author_id uuid not null references public.profiles(id) on delete restrict,
  title text not null check (char_length(trim(title)) between 3 and 120),
  body text not null check (char_length(trim(body)) between 3 and 5000),
  media_url text,
  status text not null default 'published' check (status in ('draft','published')),
  created_at timestamptz not null default now(),
  published_at timestamptz
);
create index if not exists videogram_announcements_published_idx
  on public.videogram_announcements (published_at desc)
  where status='published';
alter table public.videogram_announcements enable row level security;
drop policy if exists "published Videogram announcements readable" on public.videogram_announcements;
create policy "published Videogram announcements readable"
  on public.videogram_announcements for select to authenticated
  using (status='published');
drop policy if exists "Videogram Official can publish announcements" on public.videogram_announcements;
create policy "Videogram Official can publish announcements"
  on public.videogram_announcements for insert to authenticated
  with check (author_id=auth.uid() and author_id='ed78365d-e727-4040-943d-51fd51b37fbd'::uuid);
drop policy if exists "Videogram Official can update announcements" on public.videogram_announcements;
create policy "Videogram Official can update announcements"
  on public.videogram_announcements for update to authenticated
  using (author_id=auth.uid() and author_id='ed78365d-e727-4040-943d-51fd51b37fbd'::uuid)
  with check (author_id=auth.uid() and author_id='ed78365d-e727-4040-943d-51fd51b37fbd'::uuid);
drop policy if exists "Videogram Official can delete announcements" on public.videogram_announcements;
create policy "Videogram Official can delete announcements"
  on public.videogram_announcements for delete to authenticated
  using (author_id=auth.uid() and author_id='ed78365d-e727-4040-943d-51fd51b37fbd'::uuid);
commit;