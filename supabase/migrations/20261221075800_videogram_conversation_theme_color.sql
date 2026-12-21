alter table public.conversations add column if not exists theme_color text not null default '#81364A';
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'conversations_theme_color_check' AND conrelid = 'public.conversations'::regclass) THEN
    ALTER TABLE public.conversations ADD CONSTRAINT conversations_theme_color_check CHECK (theme_color = ANY (ARRAY['#81364A','#2563EB','#059669','#7C3AED','#DB2775','#D97706','#374151']));
  END IF;
END $$;
