# Videogram

Videogram is a Flutter Android social video application backed by Supabase. PayHero payment processing runs server-side through the existing Supabase Edge Function. **Firebase is not used.**

## Stack
- Flutter / Dart for Android
- Supabase Auth, Postgres, Storage, Realtime and Edge Functions
- PayHero for M-Pesa payment initiation and callback processing
- GitHub for source control and GitHub Actions APK builds

## Implemented app phases

### Phase 1 — Core social app
- Supabase email/password registration and sign-in, including password reset
- Home, Discover, Create, Activity and Profile navigation
- Supabase-backed feed with photo and text publishing
- Persisted post likes and comment threads
- Creator search, public follows and private-account follow requests
- Activity notifications, editable profile details and creator post history
- Database-backed post, like, comment and follow counts

### Phase 2 — Stories and Reels
- Photo and video stories with 24-hour expiry
- Story audience choices: public, followers and close friends, with an in-app close-friends list manager
- Story viewing records, creator viewer list and owner deletion
- Private Supabase Storage for story/reel media, with database-backed audience checks
- Full-screen vertical Reels feed with video playback, pause/resume and page-aware autoplay
- Reel upload, captions, hashtag extraction, likes and comments
- Database triggers maintain reel like/comment counters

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

### Phase 3 — Messaging foundation
- Direct one-to-one conversations and group conversation creation
- Supabase-backed inbox with unread counts and live message updates through Supabase Realtime
- Text, photo and video messages with private Supabase Storage uploads and signed media URLs
- Message reactions and read-state updates
- Conversation access enforced by the existing membership RLS policies
- Existing call and call-signaling tables are available for the next call-media integration; actual live audio/video transport is not yet enabled

## Planned phases
### Phase 4 — Wallet, creator rewards and tournaments
- Wallet balance, pending funds, held escrow and transaction history through the Supabase Edge API
- M-Pesa STK deposit flow through PayHero; credentials remain in Supabase Edge Function secrets and never ship in the Android app
- Creator dashboard, rewards points and challenge entry through authenticated Edge Function routes
- Tournament discovery, registration requests and registration status using Supabase tables and existing RLS policies
- No direct client-side wallet balance writes; verified payment callbacks remain the only route that credits deposits

## Planned phases
Live WebRTC audio/video media, release hardening, signed Android release builds and Play Store preparation remain in later phases.
