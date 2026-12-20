-- Correct tournament row-level visibility filters.
-- The previous policy compared r.tournament_id to itself, which did not scope
-- registrations to the match/standings tournament.
drop policy if exists tournament_matches_visible_to_participants on public.tournament_matches;
create policy tournament_matches_visible_to_participants on public.tournament_matches
for select to authenticated
using (
  player_a_uid = (select auth.uid())
  or player_b_uid = (select auth.uid())
  or private.has_videogram_permission('tournaments.view'::text)
  or exists (
    select 1 from public.tournament_registrations r
    where r.tournament_id = tournament_matches.tournament_id
      and r.player_uid = (select auth.uid())
      and r.status = 'approved'
  )
);

drop policy if exists tournament_standings_visible_to_players on public.tournament_standings;
create policy tournament_standings_visible_to_players on public.tournament_standings
for select to authenticated
using (
  player_uid = (select auth.uid())
  or private.has_videogram_permission('tournaments.view'::text)
  or exists (
    select 1 from public.tournaments t
    where t.id = tournament_standings.tournament_id
      and t.status <> 'draft'
  )
);
