# Videogram

Videogram is a Flutter Android social video application backed by Supabase. PayHero payment processing runs server-side through the existing Supabase Edge Function. **Firebase is not used.**

## Stack
- Flutter / Dart for Android
- Supabase Auth, Postgres, Storage, Realtime and Edge Functions
- PayHero for M-Pesa payment initiation and callback processing
- GitHub for source control and GitHub Actions APK builds

## Current Phase 1 app
- Supabase email/password registration and sign-in, including password reset
- Five-tab navigation: Home, Discover, Create, Activity and Profile
- Supabase-backed feed with photo and text publishing
- Public media upload to the existing `Videogram` Storage bucket
- Persisted post likes and comment threads
- Creator search, public follows and private-account follow requests
- Activity notifications from the existing database triggers
- Editable profile details, profile counts and creator post history
- Database-backed post, like, comment and follow counts

## Run locally
```bash
flutter pub get
flutter run --dart-define=SUPABASE_URL=https://YOUR_PROJECT_REF.supabase.co --dart-define=SUPABASE_ANON_KEY=YOUR_SUPABASE_ANON_KEY
```

## GitHub Actions APK build
Add these repository Actions secrets:
- `SUPABASE_URL`: `https://rmfuoeztzpqaxumcfqqj.supabase.co`
- `SUPABASE_ANON_KEY`: the Supabase project's public anon/publishable key

The workflow analyzes Dart code, runs Flutter tests, builds a debug APK, and uploads it as a GitHub Actions artifact.

Never put the Supabase service-role key, PayHero Basic Auth token, or webhook secret in the mobile app or repository. PayHero credentials remain in Supabase Edge Function secrets.

## Later phases
Stories, reels, advanced creator tools, messaging, calls, wallet, rewards, tournaments, PayHero checkout UI, and release signing will be implemented in their planned phases. Signed release APK/AAB configuration and Play Store preparation are later release tasks.
