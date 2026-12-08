# Videogram

Videogram is a Flutter Android social video application backed by Supabase. PayHero payment processing runs server-side through the existing Supabase Edge Function. **Firebase is not used.**

## Stack
- Flutter / Dart for Android
- Supabase Auth, Postgres, Storage, Realtime and Edge Functions
- PayHero for M-Pesa payment initiation and callback processing
- GitHub for source control and GitHub Actions APK builds

## Run locally
```bash
flutter pub get
flutter run --dart-define=SUPABASE_URL=https://YOUR_PROJECT_REF.supabase.co --dart-define=SUPABASE_ANON_KEY=YOUR_SUPABASE_ANON_KEY
```

## GitHub Actions APK build
Add these repository Actions secrets:
- `SUPABASE_URL`: `https://rmfuoeztzpqaxumcfqqj.supabase.co`
- `SUPABASE_ANON_KEY`: the Supabase project's public anon/publishable key

Never put the Supabase service-role key, PayHero Basic Auth token, or webhook secret in the mobile app or repository. PayHero credentials remain in Supabase Edge Function secrets.

The workflow uploads a debug APK as a GitHub Actions artifact. Signed release APK/AAB configuration and Play Store preparation are later release tasks.

## Current foundation
Includes Supabase initialization, email/password sign-up and sign-in, a five-tab app shell, profile sign-out, a Supabase-backed feed, and like actions. Discover, publishing, stories, messaging, creator tools, tournaments, wallet and payment screens will be completed in subsequent implementation phases.
