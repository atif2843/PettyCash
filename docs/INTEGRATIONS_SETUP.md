# Member management and notifications

## Database and Supabase Functions

1. Link the workspace to the intended Supabase project and review the member and
   notification migrations, including
   `supabase/migrations/20261128175000_member_usernames_and_names.sql`.
2. Apply migrations only after confirming the target project:
   `supabase db push --linked`.
3. Deploy the organization member function:
   `supabase functions deploy manage-organization-members`.
   It uses the platform-provided `SUPABASE_URL`, `SUPABASE_ANON_KEY`, and
   `SUPABASE_SERVICE_ROLE_KEY` secrets. Never put the service-role key in the
   Flutter application.
4. Deploy username sign-in with JWT verification disabled because users are
   not authenticated until this function verifies their credentials through
   Supabase Auth:
   `supabase functions deploy username-login --no-verify-jwt`.
   The function performs username-to-email lookup server-side and returns only
   the resulting auth session token. Never expose the service-role key or user
   email lookup to the Flutter client.
5. Configure Firebase Cloud Messaging before enabling Android push:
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

The Android app needs `android/app/google-services.json` and the generated
`lib/firebase_options.dart`; initialize Firebase with those options. Its push
toggle asks for OS notification permission only after the user enables it.
Android 13+ shows the permission dialog; older Android versions do not show
that dialog and normally allow notifications by default. Denying permission
leaves the live in-app inbox available. Foreground FCM messages are displayed
as Android notifications by the local notification channel; background and
terminated notifications are displayed by FCM.

The Android client registers its FCM registration token. Do not substitute the
Firebase Installation ID: the delivery function sends through the FCM HTTP v1
`message.token` field.

## Admin-created account credentials

The admin member screen creates new Auth accounts without sending an invite
email. It returns a randomly generated temporary password once, after
organization access has been saved. The admin can use **Share credentials** to
pass the username, email, and temporary password to the user out of band.
Users can sign in with either their email or globally unique username. On first
sign-in, the user must choose a new password before accessing Mizan. An admin
can also generate and share a replacement one-time password from the edit-user
dialog; the user must set a new password at their next sign-in.

## Smoke checks

- As an admin, create a new account and verify the email is confirmed without
  sending an invite. Share its username and one-time password, sign in as that user, and
  verify the forced password change gates access to organization data.
- Sign in using both the username and email for the same account. Verify a
  username already used elsewhere in Mizan is rejected.
- Add an existing Auth account and verify its current password is unchanged.
- Add an existing account to the organization, edit its first/last name,
  username, email, and roles, and
  verify the email change is immediate (admin changes are confirmed by the
  server without a second verification step).
- Generate a replacement one-time password from the edit-user dialog, share it,
  and verify it requires a password change at next sign-in.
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
  test one push while Mizan is foregrounded and another while backgrounded.
  Disable push and confirm in-app notifications continue.
