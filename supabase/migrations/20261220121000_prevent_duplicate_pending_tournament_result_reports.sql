-- A player can have only one pending report for a specific match.
-- Repeated taps/retries cannot create duplicate entries in the staff review queue.
create unique index if not exists tournament_result_reports_one_pending_per_player_match
  on public.tournament_result_reports (match_id, reporter_uid)
  where status = 'pending';
