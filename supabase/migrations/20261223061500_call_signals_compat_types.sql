alter table public.call_signals drop constraint if exists call_signals_type_check;
alter table public.call_signals add constraint call_signals_type_check check (type = any (array['offer','answer','ice_candidate','ice','candidate','hangup','reject','renegotiate']));
