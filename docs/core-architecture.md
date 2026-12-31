# Core application architecture

This is the first step of the platform simplification. It does not replace the
database workflow engine or the specialist domains. It gives the core work
surface a small application boundary that can be extended one vertical slice at
a time.

## Boundaries

```text
Server page
  -> lib/core/queries.ts       read model for one screen
  -> lib/session.ts             signed-in session
  -> Supabase user client       RLS-filtered reads

Client action
  -> lib/actions.ts             compatibility facade
  -> lib/core/commands.ts       command transport
  -> public.command()           authorization, transaction, idempotency, audit
```

`lib/core` is server-only for reads and is the home for core application policy.
Pages render a read model; they do not decide which database tables to query or
how several gates become one decision row.

## Implemented slices

- `loadHomeModel`: Home data and request links.
- `loadTaskList`: task query, view/filter validation, owner filtering, grouping,
  and “look here first” selection.
- `loadDecisionDesk`: decision queue, closed decisions, selected request, and
  next-request selection.
- `lib/core/workspaces.ts`: typed workspace loaders for Projects, Documents,
  Reports, Purchasing, Stock, Contracts, and Office.
- `groupDecisionGates`: pure policy that collapses multiple approval gates into
  one queue item.
- `lib/core/commands.ts`: the explicit command gateway. It retains input
  validation and cache invalidation at the application edge while the database
  remains the authority for permissions and state transitions.

The old `lib/actions.ts` path is intentionally retained as a thin compatibility
facade. All authenticated RPC reads now enter through `lib/core/queries.ts`;
specialist pages still use its compatibility `read` export until their
screen-specific loader is extracted. This lets the remaining detail and admin
screens migrate without changing behavior or requiring a flag-day edit.

## Why this is simpler

1. Screen components no longer assemble authorization-sensitive queries.
2. URL parsing and list ordering have one implementation per core workflow.
3. Pure decision grouping can be tested without a database.
4. The security model is unchanged: reads use the caller's session and writes
   still go through the audited, idempotent database command.
5. Specialist domains remain isolated until their own read models are ready.

## Next migration order

1. Extract the project workspace into `loadProjectModel`, including its
   documents, tasks, approvals, and history.
2. Extract documents and reports as separate read models.
3. Move client components from `lib/actions.ts` to `lib/core/commands.ts`.
4. Add contract tests for each read model against the existing PGlite/RLS
   acceptance stack.
5. Move the remaining direct table reads used by detail/admin forms into named
   loaders under `lib/core/workspaces.ts`.
6. Only after those slices are stable, consider consolidating database read
   functions or migrations. The current database is the proven policy engine
   and should not be rewritten as part of a UI/application-layer cleanup.
