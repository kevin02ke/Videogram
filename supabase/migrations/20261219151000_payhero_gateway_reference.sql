-- Store the provider-side reference returned by PayHero separately from the merchant reference.
alter table public.financial_transactions add column if not exists gateway_reference text;
notify pgrst, 'reload schema';
