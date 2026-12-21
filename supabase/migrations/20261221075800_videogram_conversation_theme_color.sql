alter table public.conversations add column if not exists theme_color text not null default '#81364A';
alter table public.conversations add constraint conversations_theme_color_check check (theme_color = any (array['#81364A','#2563EB','#059669','#7C3AED','#DB2777','#D97706','#374151']));
