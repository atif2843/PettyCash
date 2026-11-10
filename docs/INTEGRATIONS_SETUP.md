# Member management and notifications

## Database and Supabase Functions

1. Link the workspace to the intended Supabase project and review the pending migration:
   `supabase/migrations/20261109000000_member_management_and_notifications.sql`.
2. Apply the migration only after confirming the target project:
   `supabase db push --linked`.
3. Deploy the organization member function:
   `supabase functions deploy manage-organization-members`.
   It uses the platform-provided `SUPABASE_URL`, `SUPABASE_ANON_KEY`, and
   `SUPABASE_SERVICE_ROLE_KEY` secrets. Never put the service-role key in the
   Flutter application.
4. Configure Firebase Cloud Messaging before enabling Android push:
   - Create a Firebase project and register the Android app using
     `com.example.pettycash`.
   - Add the generated Android Firebase configuration and complete the
     FlutterFire Android setup for this project.
   - Deploy `deliver-push-notification` with JWT verification disabled because
     database webhooks authenticate using the separate shared secret:
     `supabase functions deploy deliver-push-notification --no-verify-jwt`.
   - Add the Firebase service-account JSON and a long random webhook secret to
     Supabase Edge Function secrets as `FCM_SERVICE_ACCOUNT_JSON` and
     `NOTIFICATION_WEBHOOK_SECRET`.
   - In Supabase Database Webhooks, create an `INSERT` webhook for
     `public.notifications`. Send its record as JSON to
     `https://<project-ref>.supabase.co/functions/v1/deliver-push-notification`
     with the header `x-notification-webhook-secret` set to the same webhook
     secret. Do not commit Firebase configuration or service-account secrets.

The app's push toggle asks for Android notification permission only after the
user enables it. Declining permission leaves the live in-app notification inbox
available. Until Firebase is configured, enabling push reports that setup is
incomplete rather than silently pretending push is active.

## Smoke checks

- As an admin, invite a new email and verify the user appears with the selected
  roles after accepting the invite.
- Add an existing account to the organization, edit its name/email/roles, and
  verify the email change is immediate (admin changes are confirmed by the
  server without a second verification step).
- Deactivate and reactivate a member. Verify deactivation removes access only
  from this organization and does not delete the Auth account or financial
  history.
- Try to deactivate or demote the last active admin; the change must be
  rejected.
- Submit and review a cash request and expense report, then record a cash
  disbursement and return. Verify only the relevant members receive in-app
  notifications and the unread badge updates without navigation or refresh.
- On an Android 13+ device, enable push and verify the OS permission prompt is
  shown then, not at app launch. With Firebase and the database webhook set up,
  verify background delivery; disable push and confirm in-app notifications
  continue.
