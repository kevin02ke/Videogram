-- Callback records need an owner and processing source for reconciliation/audit.
alter table public.payment_callbacks add column if not exists uid text;
alter table public.payment_callbacks add column if not exists source text;
notify pgrst, 'reload schema';
