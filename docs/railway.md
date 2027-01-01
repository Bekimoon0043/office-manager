# Everything on Railway

The platform runs as four services in one Railway project. Supabase is not needed.

| Service | What it is | Keeps data |
| --- | --- | --- |
| Postgres | The Railway database | All records and logins, on its own volume |
| `data` | Logins, access rules, files and backups (`Dockerfile.data`) | Documents and photos, on a volume at `/data` |
| website | The pages (`Dockerfile`) | No |
| `worker` | Reminders, escalations and daily reports | No |

The new database starts empty, with the reference data and the two managers. Records are not taken over from Supabase.

## Set it up

1. **Keys.** On your computer: `npm run railway:keys -- https://<address of the website>`. It writes the variables of every service to `.env.railway`. Keep this file private, and keep a copy in a password manager.
2. **Database.** In the Railway project: New, Database, PostgreSQL. Leave its name as `Postgres`.
3. **Data service.** New, GitHub Repo, this repository. Then:
   - Name it exactly `data`.
   - Settings, Config-as-code: `/railway.data.json`.
   - Right-click the service, Attach Volume, mount path `/data`.
   - Settings, Networking: generate a domain.
   - Variables, Raw Editor: paste the block "data" from `.env.railway`, then deploy.
   - Wait until `https://<data address>/healthz` answers `{"ok":true}`.
4. **Website.** Variables, Raw Editor: replace the old `SUPABASE` variables with the block of the website, then redeploy. The address is built into the pages, so a restart alone is not enough.
5. **Worker.** The same with the block "worker".
6. **First logins.** Copy the block of the website into `.env.local`, and write the real address of the data service in place of `${{data.RAILWAY_PUBLIC_DOMAIN}}`. Then:

   ```
   npm run bootstrap -- LC-E-0001 <email of Burook Mesfin>
   npm run bootstrap -- LC-E-0002 <email of Samuel Fissiha>
   ```

   Each prints a link that works once. Everybody else gets a login under Administration, People.
7. **Phone app.** Build it again with the new address and key (`android/README.md`). An older app keeps asking the old address.
8. Check it: sign in, upload a file and open it, download a backup. Delete the Supabase project only after that.

New versions of the database are applied by the `data` service when it starts. Nothing has to be pasted into an SQL editor.

## Backup to your computer

Administration, Backup, **Download backup**. Only management sees it: the file holds every record, and the logins. Each download is recorded, and the other managers are told.

Download one every week, and before every new version. Keep it on a private, encrypted drive and keep several older ones. Windows 11 opens the `.tar` file with a double click; the documents and photos are under `files`.

## Restore a backup

This replaces everything that is in the platform now.

1. On the `data` service set `ALLOW_RESTORE` to `yes` and wait until it runs again.
2. With the address and the server key in `.env.local`: `npm run restore -- <backup.tar> REPLACE`. A damaged file is refused before anything changes.
3. Remove `ALLOW_RESTORE`. Sign in and check the newest records.

If restoring fails, the present records stay as they are. After a successful one, the replaced database is kept as `railway_replaced` until the next restore. The volume needs free space for the backup file while it is being restored.

## Forgotten passwords

A manager or the platform operator gives a new link under Administration, People. To send links by email instead, set `GOTRUE_SMTP_HOST`, `GOTRUE_SMTP_PORT`, `GOTRUE_SMTP_USER`, `GOTRUE_SMTP_PASS` and `GOTRUE_SMTP_ADMIN_EMAIL` on `data`.

## If a key leaks

Delete `.env.railway`, create new keys, paste all three blocks and redeploy. Everybody signs in again, and the phone app must be built again.
