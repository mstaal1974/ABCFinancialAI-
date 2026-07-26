-- ============================================================================
-- Enable administrator rights (bootstrap / grant admin)  —  P&L upload fix
-- ============================================================================
-- SYMPTOM THIS FIXES
--   On the "P&L vs Budget" page the Xero P&L upload box is greyed out with the
--   notice "Uploading or reverting the shared Xero actuals is an administrator-
--   only action." The upload is gated behind the caller's platform role, which
--   is read from public.user_roles (see src/App.tsx sbGetMyRole). If your account
--   has no `admin` row there, the app treats you as a read-only member and the
--   database RLS on public.xero_actuals independently rejects the write.
--
-- HOW TO USE
--   1. Run db/roles_and_rls.sql FIRST (it creates user_roles + public.is_admin()
--      and the RLS policies this depends on). This file will also create the
--      user_roles table if it is somehow missing, but it does NOT set up the
--      is_admin() helper or the table RLS — roles_and_rls.sql is the real setup.
--   2. Set the admin email below (defaults to the platform administrator).
--   3. Paste this whole file into the Supabase SQL editor and Run.
--   4. Sign out and back in to the app so the client re-reads your role. The
--      upload box on "P&L vs Budget" becomes active.
--
-- Idempotent and safe to re-run.
-- ============================================================================

-- Safety net: ensure the roles table exists even if roles_and_rls.sql has not
-- been applied yet. (roles_and_rls.sql remains the authoritative setup — it also
-- creates public.is_admin() and the row-level-security policies. Grant alone is
-- not enough: without those policies the upload still fails at the database.)
create table if not exists public.user_roles (
  user_id    uuid primary key references auth.users(id) on delete cascade,
  role       text not null default 'member' check (role in ('admin','member')),
  updated_at timestamptz not null default now()
);

-- ── Grant admin ─────────────────────────────────────────────────────────────
-- Change this to the account that should administer the platform. The email must
-- match a user in Auth → Users exactly (case-sensitive as stored).
do $$
declare
  admin_email text := 'mstaal@abctraining.edu.au';   -- ← set your admin email
  uid uuid;
begin
  select id into uid from auth.users where email = admin_email;

  if uid is null then
    raise exception
      'No auth user found for %. Create/confirm the login in Auth → Users first, then re-run.',
      admin_email;
  end if;

  insert into public.user_roles (user_id, role)
  values (uid, 'admin')
  on conflict (user_id) do update
    set role = 'admin', updated_at = now();

  raise notice 'Granted admin to % (user_id %).', admin_email, uid;
end $$;

-- ── Verify ──────────────────────────────────────────────────────────────────
-- Expect one row with role = 'admin' for your email.
select u.email, r.role, r.updated_at
from   public.user_roles r
join   auth.users u on u.id = r.user_id
where  u.email = 'mstaal@abctraining.edu.au';   -- ← same email as above

-- Confirm the xero_actuals write policy exists and is admin-gated (should list
-- the "xero_actuals_write" policy created by db/xero_actuals.sql). If this
-- returns no rows, run db/xero_actuals.sql (which requires public.is_admin()).
select policyname, cmd, qual, with_check
from   pg_policies
where  schemaname = 'public' and tablename = 'xero_actuals';
