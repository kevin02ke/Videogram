# Videogram

A Flutter Android social video and creator platform.

## Project constraints

- Built from scratch; no ready-made application template or copied application code.
- Backend: Supabase (Postgres, Auth, Storage, Realtime, and Edge Functions).
- Source control: GitHub.
- Payments: PayHero dynamic payment links, integrated through Supabase Edge Functions.
- Firebase is not used.

## Development status

The repository is being initialized for the ongoing five-phase build. APK/AAB packaging is deferred until Phase 5. Each phase is completed and verified before moving on.

## Planned phases

1. Foundation, authentication, and Supabase connection.
2. Social feed, profiles, follows, comments, stories, and reels.
3. Messaging, in-app notifications, and tournaments.
4. Rewards, wallet, payments, creator earnings, security, and testing.
5. Release build, signing, and Play Store preparation.

## Security

Never commit Supabase service-role/secret keys, PayHero Basic Auth credentials, channel secrets, signing keys, or other private credentials. Store backend secrets in Supabase project secrets.
