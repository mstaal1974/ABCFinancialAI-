# Supabase setup & admin rights

The browser talks directly to Supabase with the anon key + a per-user JWT; there
is no application server, so **Postgres row-level security (RLS) is the only
thing enforcing authorisation**, and platform roles live in the
`public.user_roles` table. Admin-only actions — uploading/reverting the shared
Xero P&L, "Reset all data", restoring from the audit log — are gated both in the
UI (`isAdmin`) and at the database (RLS calling `public.is_admin()`).

## Why the "P&L vs Budget" upload is greyed out

The Xero P&L upload box shows *"Uploading or reverting the shared Xero actuals is
an administrator-only action"* when your account is not an admin. The app reads
your role from `public.user_roles` (`sbGetMyRole` in `src/App.tsx`) and
**defaults to `member` (least privilege)** whenever the table is missing, you
have no row, or the query fails. So the upload is disabled if either:

1. the migrations were never run (no `user_roles` table / `is_admin()` function), or
2. they were run, but **no `admin` row exists for your account** yet.

Fix = run the migrations (once per project) and grant your account admin.

## Run order (Supabase SQL editor)

Run each file once, in this order. Later files depend on `public.is_admin()`
from the first, and all are idempotent (safe to re-run).

| # | File | Creates / does |
|---|------|----------------|
| 1 | `db/roles_and_rls.sql` | `user_roles` table, `is_admin()` helper, RLS on core tables. **Required first.** |
| 2 | `db/xero_actuals.sql`  | Shared `xero_actuals` table + admin-gated write policy (the P&L upload target). |
| 3 | `db/scenarios.sql`     | `scenarios` + `enrolment_plans` (owner-or-admin write). Optional. |
| 4 | `db/audit_triggers.sql`| DB-level audit capture on every change. Optional but recommended. |
| 5 | `db/audit_hash_chain.sql` | Tamper-evident hash chaining on the audit log. Optional. |
| — | `db/enable_admin.sql`  | **Grant your account admin** (bootstrap). Run after #1–#2. |

> ⚠️ `roles_and_rls.sql` warns: Postgres combines permissive policies with `OR`.
> If an old `using (true)` policy still exists on a table, the tighter policies do
> nothing. Inspect and drop stragglers:
> ```sql
> select tablename, policyname, cmd, qual, with_check
>   from pg_policies where schemaname = 'public' order by tablename;
> ```

## Grant admin (enable your P&L upload)

Open `db/enable_admin.sql`, set `admin_email` to your login, and run it. It
grants admin to that account and prints verification. The account **must already
exist in Auth → Users** (the script raises a clear error if not).

Quick one-liner equivalent:

```sql
insert into public.user_roles (user_id, role)
select id, 'admin' from auth.users where email = 'mstaal@abctraining.edu.au'
on conflict (user_id) do update set role = 'admin', updated_at = now();
```

Then **sign out and back in** so the client re-reads your role — the upload box
on "P&L vs Budget" becomes active.

## Verify it worked

```sql
-- 1. Your role is admin
select u.email, r.role
from   public.user_roles r join auth.users u on u.id = r.user_id
where  u.email = 'mstaal@abctraining.edu.au';        -- expect role = admin

-- 2. The upload target is admin-gated
select policyname, cmd from pg_policies
where  schemaname = 'public' and tablename = 'xero_actuals';  -- expect xero_actuals_write

-- 3. is_admin() resolves true for you (run while signed in via the app / with your JWT)
select public.is_admin();
```

## Notes

- Roles default to `member`; grant `admin` deliberately. Thereafter admins manage
  roles through the `user_roles_admin_write` policy.
- `is_admin()` is `security definer` with a fixed `search_path` so it can read
  `user_roles` without tripping RLS recursion — do not change that.
- If `xero_actuals` does not exist, the app silently falls back to per-browser
  `localStorage`, which caused the historical "different logins, different
  numbers" bug — running #2 above is what makes the P&L org-wide.
