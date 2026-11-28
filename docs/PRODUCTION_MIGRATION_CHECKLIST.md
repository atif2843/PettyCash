# Mizan Production Supabase Migration Checklist

Use this checklist when preparing and launching the production Supabase project. The recommended approach is to create a separate production project and keep the current project for development or staging.

> **Do not use production for migration rehearsals.** Test the complete process against a clean non-production project first. Do not delete data from the current project as a substitute for creating an isolated production environment.

## 1. Migration scope and ownership

- [ ] Decide whether production starts empty or needs real business data migrated.
- [ ] List the data that must move: organizations, users, memberships, roles, requests, approvals, cash accounts, transactions, expense reports, attachments, and audit history.
- [ ] Identify and exclude dummy/test users and records from any production import.
- [ ] Decide how existing users will authenticate after cutover, including invitations or password resets.
- [ ] Assign a production owner and identify who can approve the migration and rollback.
- [ ] Record the planned migration window, user impact, go/no-go criteria, and communications.

## 2. Create and secure the production project

- [ ] Create a separate Supabase project in the intended organization and region.
- [ ] Confirm the project name and region before applying migrations or importing data.
- [ ] Configure backups and retention; confirm how to restore the project.
- [ ] Restrict dashboard access to authorized operators and enable MFA for project owners.
- [ ] Use production-specific credentials and secrets; do not reuse staging credentials.
- [ ] Record the production project URL and client publishable key in the approved configuration store.
- [ ] Never put a `service_role` key in the Flutter app, web build, or other client-side code.

## 3. Rehearse and apply database migrations

- [ ] Review the migration files in [`supabase/migrations/`](../supabase/migrations/) and confirm they are the intended, complete source of the production schema.
- [ ] Check the worktree and migration history for missing, deleted, duplicate, or manually applied migrations before deploying.
- [ ] Apply the complete migration sequence to a clean non-production project.
- [ ] Review the planned SQL changes before applying them to production.
- [ ] Confirm the remote migration history matches the repository after deployment.
- [ ] Verify expected schemas, tables, columns, indexes, constraints, sequences, database functions/RPCs, triggers, and extensions.
- [ ] Verify Row Level Security (RLS) is enabled on all intended tables.
- [ ] Test RLS policies and table/sequence grants for each required role. The repository has a lockdown migration, so verify later migrations restore only the intended client privileges.
- [ ] Confirm organization-scoped records cannot be read or changed by users outside that organization.
- [ ] Do not use destructive reset, drop, or truncate operations against production.

## 4. Plan and validate data migration

- [ ] Take a backup of the source project and confirm that it is usable before exporting data.
- [ ] Test the export/import process on a disposable project before the production run.
- [ ] Preserve Auth user IDs where business records depend on them, or explicitly map and update every dependent record.
- [ ] Do not copy test accounts, development credentials, or unwanted notification/device tokens into production.
- [ ] Define how attachments and other Storage objects will be copied and how their database references will be updated.
- [ ] Define a write freeze or final-delta plan if source data will continue changing during migration.
- [ ] Compare source and destination record counts and key financial totals after import.
- [ ] Validate request numbering, balances, currency, timezone, approvals, and audit history after import.
- [ ] Record the import results and resolve discrepancies before cutover.

## 5. Configure Supabase services and integrations

- [ ] Configure production Auth providers, site URL, redirect/callback URLs, email templates, and email delivery.
- [ ] Test sign-in, invitation, password reset, and initial-password flows with production settings.
- [ ] Confirm the receipt/attachment Storage bucket exists and has the intended private/public access, policies, and upload limits.
- [ ] Deploy the required Edge Functions and configure their production secrets.
- [ ] Review each Edge Function's JWT verification setting. In particular, verify that any function configured with `verify_jwt = false` is intentionally public and has appropriate input validation and abuse protections.
- [ ] Configure and test database webhooks, Realtime publications, scheduled jobs, or other dashboard-managed resources used by the app.
- [ ] Configure production Firebase/FCM credentials and verify the Firebase project matches the production app.
- [ ] Confirm push notifications are opt-in as intended and test device registration and delivery on supported platforms.
- [ ] Verify function, webhook, and notification failures are visible in logs and have an owner for investigation.

## 6. Configure app release builds

- [ ] Point web, Android, and iOS release builds to the production Supabase URL and publishable key.
- [ ] Review [`lib/core/config/supabase_config.dart`](../lib/core/config/supabase_config.dart) and ensure release builds cannot silently fall back to development project values.
- [ ] Keep staging and production configuration separate and make it easy to identify which environment a build targets.
- [ ] Verify production builds do not contain a `service_role` key or other server-only secrets.
- [ ] Confirm production Auth redirect URLs, app links, and platform-specific settings match the released app.
- [ ] Build each target using the documented production configuration and verify it connects to the intended project.

## 7. Run production-readiness tests

- [ ] Test access as anonymous, ordinary member, requester, approver, administrator, and service role as applicable.
- [ ] Test organization setup, member invitation, role assignment, role changes, and deactivation.
- [ ] Test cash request submission, approval, disbursement, and request history.
- [ ] Test expense entry, receipt upload, expense reports, review, and report history.
- [ ] Test cash returns, remainders, account deactivation, and reconciliation.
- [ ] Verify currency, timezone, balances, totals, and reports across representative scenarios.
- [ ] Confirm unauthorized users cannot access financial records or attachments through the API or Storage.
- [ ] Test notifications, read/unread state, push preferences, and delivery.
- [ ] Verify audit events are recorded for sensitive membership and financial actions.
- [ ] Check application, database, Auth, Storage, Edge Function, webhook, and Realtime logs for unexpected errors.

## 8. Cut over and retain a rollback path

- [ ] Take a final source backup before the production import or cutover.
- [ ] Confirm the deployed migration history, production configuration, data validation, and smoke tests are all green.
- [ ] Freeze writes or apply the agreed final-delta process if migrating live data.
- [ ] Switch users to the production release only after the go/no-go checks pass.
- [ ] Keep the existing project available as staging or read-only during the transition; do not delete it as part of production setup.
- [ ] Document rollback criteria, decision owner, and steps to restore service.
- [ ] Remember that database rollback may require a forward-fix or restore; do not assume an applied migration can simply be undone.

## 9. Monitor after launch

- [ ] Monitor app, database, Auth, Storage, Edge Function, webhook, and notification errors after release.
- [ ] Check sign-in failures, attachment access, financial workflow failures, and push delivery.
- [ ] Confirm backups continue to run and that an authorized operator can restore them.
- [ ] Record the release version, applied migration state, and production configuration changes.
- [ ] Review access and operational alerts after the initial launch period.

## Go/no-go sign-off

- [ ] Production project is separate from development/staging and its identity has been verified.
- [ ] Migrations and any data import have been rehearsed and validated.
- [ ] RLS, grants, Auth, Storage, Edge Functions, and integrations have passed their checks.
- [ ] Production builds have been verified against the production project.
- [ ] Critical financial workflows and rollback procedures have been tested.
- [ ] Migration owner has approved the cutover.
