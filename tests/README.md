# Tests

`npm test` runs the acceptance tests on an in-process Postgres (PGlite) with every migration, under the same roles and policies as production.

`npm run dev:local` starts an in-memory stand-in for the Supabase API with sample people from `local-stack/seed.mjs`. Add `-- --bare` to start with only what the migrations contain, or `-- --prod` to build and serve the production build. Data is lost when it stops.

While it runs, this signs in as the sample people, opens every page they can reach and reports missing pages, errors and raw codes:

```
node --env-file=tests/local-stack/.env.stack tests/local-stack/crawl.mjs
```

Nothing in this folder is copied into the deployed image (`.dockerignore`).
