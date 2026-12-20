-- Tournament match-result reports and secure staff review queue.
create table if not exists public.tournament_result_reports (
  id text primary key,
  tournament_id text not null references public.tournaments(id) on delete cascade,
  match_id text not null references public.tournament_matches(id) on delete cascade,
  reporter_uid uuid not null references auth.users(id) on delete cascade,
  player_a_score integer not null check (player_a_score between 0 and 99),
  player_b_score integer not null check (player_b_score between 0 and 99),
  evidence_url text,
  note text not null default '',
  status text not null default 'pending' check (status in ('pending','approved','rejected','disputed')),
  reviewed_by_uid uuid references auth.users(id),
  review_note text not null default '',
  created_at timestamptz not null default now(),
  reviewed_at timestamptz
);
create index if not exists tournament_result_reports_queue_idx on public.tournament_result_reports(status,created_at desc);
create index if not exists tournament_result_reports_match_idx on public.tournament_result_reports(match_id,created_at desc);
alter table public.tournament_result_reports enable row level security;
grant select,insert,update on public.tournament_result_reports to authenticated;

drop policy if exists tournament_result_reports_select_participant_or_admin on public.tournament_result_reports;
create policy tournament_result_reports_select_participant_or_admin on public.tournament_result_reports
for select to authenticated using (
 reporter_uid=(select auth.uid())
 or private.has_videogram_permission('tournaments.manage'::text)
 or exists (select 1 from public.tournament_matches m where m.id=tournament_result_reports.match_id and ((m.player_a_uid=(select auth.uid())) or (m.player_b_uid=(select auth.uid()))))
);

drop policy if exists tournament_result_reports_insert_participant on public.tournament_result_reports;
create policy tournament_result_reports_insert_participant on public.tournament_result_reports
for insert to authenticated with check (
 reporter_uid=(select auth.uid())
 and status='pending'
 and reviewed_by_uid is null
 and reviewed_at is null
 and exists (
  select 1 from public.tournament_matches m
  where m.id=tournament_result_reports.match_id
   and m.tournament_id=tournament_result_reports.tournament_id
   and m.status not in ('completed','cancelled','disputed')
   and ((m.player_a_uid=(select auth.uid())) or (m.player_b_uid=(select auth.uid())))
 )
);

drop policy if exists tournament_result_reports_admin_update on public.tournament_result_reports;
create policy tournament_result_reports_admin_update on public.tournament_result_reports
for update to authenticated using (private.has_videogram_permission('tournaments.manage'::text))
with check (private.has_videogram_permission('tournaments.manage'::text));

drop policy if exists tournament_matches_admin_update on public.tournament_matches;
create policy tournament_matches_admin_update on public.tournament_matches for update to authenticated
using (private.has_videogram_permission('tournaments.manage'::text))
with check (private.has_videogram_permission('tournaments.manage'::text));

drop policy if exists tournament_standings_admin_write on public.tournament_standings;
create policy tournament_standings_admin_write on public.tournament_standings
for all to authenticated using (private.has_videogram_permission('tournaments.manage'::text))
with check (private.has_videogram_permission('tournaments.manage'::text));
