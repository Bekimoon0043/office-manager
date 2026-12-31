# Luxurycon for Android

A native app (Kotlin, Jetpack Compose) for the same accounts, records and rules as the website. It signs in to the same
Supabase project and uses the same commands, so a decision made on the phone is the decision on the website.

## What each role gets

The bottom bar, the large buttons and the lists on Home follow the job (`domain/Roles.kt`).

| Role | Pages on the bar, between Home and More |
| --- | --- |
| Management | Decisions, Projects, People |
| Technical authority | Decisions, Quality, Projects |
| Financial authority | Decisions, Buying, Contracts |
| Platform operator | People, Tasks, Office |
| Read-only reviewer | Reports, Projects, Documents |
| Division lead | Tasks, Projects, Reports |
| Project owner | Projects, Tasks, Reports |
| Independent reviewer | Decisions, Quality, Documents |
| Document controller | Documents, Tasks, Renewals |
| Authorized signatory | Decisions, Contracts, Documents |
| Accountant | Buying, Contracts, Tasks |
| Purchasing executor | Buying, Stock, Tasks |
| Custodian | Stock, Buying, Tasks |
| Asset holder | Stock, Tasks, Documents |
| External processor | Renewals, Tasks, Buying |
| Software contributor | Tasks, Projects, Documents |
| Technical contributor | Tasks, Projects, Quality |
| Employee | Tasks, Reports, Documents |

Somebody with several roles switches between them on Home. This changes only what the app shows first. What a person may
read and do is decided by the database, exactly as on the website.

Done in the app: tasks and their actions, evidence from the camera, new work and reminders, daily logs, decisions,
documents, people and roles, own password and two-step sign-in. Goods, purchases, contracts, inspections and renewals are
listed in the app; the entry itself opens on the website, because it needs the tables and papers beside it.

## Build

Needs JDK 17 and the Android SDK (platform 35). The public settings come from `NEXT_PUBLIC_SUPABASE_URL` and
`NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY` (or `_ANON_KEY`) in the website's `.env.local`, or from `android/local.properties`:

```properties
supabase.url=https://YOUR-PROJECT.supabase.co
supabase.key=YOUR-PUBLIC-KEY
web.url=https://YOUR-SITE
```

Never put the secret (service) key here. Everything in an app can be read by whoever has the app.

```
cd android
gradlew assembleRelease      app/build/outputs/apk/release/app-release.apk
gradlew testDebugUnitTest    rules, and the pages of each role when `npm run dev:local` runs
gradlew recordRoborazziDebug the same, with pictures in app/build/pages
```

Raise `versionCode` and `versionName` in `app/build.gradle.kts` for each new version.

## The signing key

`android/keystore/` holds the key that signs the app and its password. It is not in git. **Keep a copy somewhere safe:**
a phone accepts an update only if the same key signed it. Without the key everybody must remove the app and install a new
one.
