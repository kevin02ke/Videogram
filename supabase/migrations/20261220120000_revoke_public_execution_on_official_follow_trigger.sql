-- Trigger functions are invoked by PostgreSQL triggers and do not need client EXECUTE grants.
-- Restrict this SECURITY DEFINER trigger function from direct API calls.
revoke execute on function public.auto_follow_videogram_official() from anon, authenticated;
