# Putting the platform online

**The company runs everything on Railway: follow [railway.md](railway.md).** This page describes the other way, with a hosted Supabase project.

You need a Supabase account, a Railway account, and Node 22.9 or later on one computer. Do the steps in order.

## 1. Database (Supabase)

1. Create a new, empty project. Choose a region near the office and keep the database password in a password manager.
2. Open **SQL Editor**. Run the files in `supabase/setup/` one after another, `01` to `10`: open a file, copy everything, paste, **Run**. Supabase may warn about destructive statements or tables without row level security; confirm. Each file ends with "File … is done". A file that fails leaves nothing behind, and a file cannot run twice or out of order.
   With the Supabase CLI instead: `supabase link --project-ref <ref>`, then `supabase db push`.
3. **Authentication**:
   - Sign In / Providers: turn off "Allow new users to sign up". Logins are issued inside the platform.
   - URL Configuration: set the Site URL to the public address of the platform, and add `https://<address>/auth/callback` to the redirect URLs. "Forgot password" needs it.
   - Multi-Factor: check that the authenticator app (TOTP) is enabled.
   - Password settings: at least 10 characters, and turn on the check against leaked passwords if your plan has it.
   - SMTP: "Forgot password" sends an email. Set your own mail server for it. Without one, a manager issues a link under Administration, People.
4. **Project Settings, API Keys and JWT Keys**: use the current signing keys (asymmetric). The platform then checks sessions itself instead of asking Supabase on every page, which is faster.
5. **Backups**: check what your plan keeps. Turn on point-in-time recovery before real records are entered, if the plan offers it.

The database starts with the reference data of the specification and two people, Burook Mesfin and Samuel Fissiha. It contains no sample records.

## 2. Web service (Railway)

1. Put this folder in a **private** GitHub repository, then in Railway: New Project, Deploy from GitHub repo. `railway.json` sets the build, the start command and the health check.
2. Settings, Networking: generate a domain or add your own.
3. Variables. Set all of them before the first build, because names that start with `NEXT_PUBLIC_` are built into the pages:

| Variable | Value |
| --- | --- |
| `NEXT_PUBLIC_SUPABASE_URL` | Project URL from Supabase |
| `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY` | Publishable key. With an older project, set `NEXT_PUBLIC_SUPABASE_ANON_KEY` to the anon key instead |
| `SUPABASE_SERVICE_ROLE_KEY` | Secret key. Mark it as sealed in Railway |
| `NEXT_PUBLIC_APP_URL` | `https://${{RAILWAY_PUBLIC_DOMAIN}}`, or your own address, without a slash at the end |

## 3. Worker service (Railway)

Without it there are no reminders, escalations or daily reports.

1. In the same project: New, GitHub Repo, the same repository again.
2. Settings, Config-as-code: `/railway.worker.json`. Give it no public domain.
3. Variables: `NEXT_PUBLIC_SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY`, as above.

Optional:

| Variable | Service | Purpose |
| --- | --- | --- |
| `WORKER_INTERVAL_SECONDS` | worker | Seconds between rounds, 60 if empty |
| `NEXT_PUBLIC_VAPID_PUBLIC_KEY` | web and worker | Device notifications. Create a pair with `npx web-push generate-vapid-keys` |
| `VAPID_PRIVATE_KEY`, `VAPID_SUBJECT` | worker | The other half of the pair, and `mailto:` with an address of IT |
| `ANTHROPIC_API_KEY` | worker | Only after management has allowed the language model in the platform |

## 4. First logins

On your computer, copy `.env.example` to `.env.local` and fill in the four variables of the web service. Then, once for each manager:

```
npm ci
npm run bootstrap -- LC-E-0001 <email of Burook Mesfin>
npm run bootstrap -- LC-E-0002 <email of Samuel Fissiha>
```

Each command prints a link that works once. Hand it over in person. Delete `.env.local` afterwards: it holds the secret key. Everybody else gets a login under Administration, People.

## 5. Check before people use it

- [ ] `https://<address>/healthz` answers `{"ok":true}`.
- [ ] Both managers can sign in, and have set up two-step sign-in under My account.
- [ ] Home shows no warning that the background service has not run. The worker log says "worker started".
- [ ] Upload a file under Documents and open it again.
- [ ] "Forgot password" sends an email that leads back to the platform.
- [ ] Supabase, Advisors, Security shows no error for the schema `public`.
- [ ] Management has gone through [before-first-use.md](before-first-use.md).

## Later versions

1. Run `npm test`. Take a backup if the version contains a new file in `supabase/migrations/`.
2. Apply new migrations first (`supabase db push`, or run only the new file from `supabase/updates/` in the SQL editor), then push the code. Railway replaces the running version only after the health check answers.
3. Watch the logs of both services for 15 minutes.

**Go back** when people cannot sign in, pages show errors, or the worker reports failed cycles in a row: Railway, Deployments, the previous version, Redeploy. A database change is not undone by this. Correct it with a new migration, or restore the backup, which also loses everything entered since.

**If the secret key leaks:** create a new one in Supabase, set it on both services, redeploy, then remove the old one.
