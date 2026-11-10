import { createClient } from "npm:@supabase/supabase-js@2";
import { importPKCS8, SignJWT } from "npm:jose@5.9.6";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "content-type, x-notification-webhook-secret",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function respond(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (request.method !== "POST") {
    return respond({ error: "Method not allowed." }, 405);
  }

  const expectedSecret = Deno.env.get("NOTIFICATION_WEBHOOK_SECRET");
  if (
    !expectedSecret ||
    request.headers.get("x-notification-webhook-secret") !== expectedSecret
  ) {
    return respond({ error: "Unauthorized notification webhook." }, 401);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const serviceAccountJson = Deno.env.get("FCM_SERVICE_ACCOUNT_JSON");
  if (!supabaseUrl || !serviceRoleKey || !serviceAccountJson) {
    console.error("Push delivery is missing required Supabase or FCM secrets.");
    return respond({ error: "Push delivery is not configured." }, 500);
  }

  try {
    const body = await request.json();
    const notificationId = String(
      body.notificationId ?? body.record?.id ?? "",
    ).trim();
    if (!notificationId) {
      return respond({ error: "A notification ID is required." }, 400);
    }

    const serviceClient = createClient(supabaseUrl, serviceRoleKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: notification, error: notificationError } = await serviceClient
      .from("notifications")
      .select(
        "id, organization_id, user_id, title, body, entity_type, entity_id",
      )
      .eq("id", notificationId)
      .maybeSingle();
    if (notificationError) throw notificationError;
    if (!notification) return respond({ delivered: 0, skipped: true });

    const { data: membership, error: membershipError } = await serviceClient
      .from("organization_members")
      .select("user_id")
      .eq("organization_id", notification.organization_id)
      .eq("user_id", notification.user_id)
      .eq("is_active", true)
      .maybeSingle();
    if (membershipError) throw membershipError;
    if (!membership) return respond({ delivered: 0, skipped: true });

    const { data: preferences, error: preferencesError } = await serviceClient
      .from("notification_preferences")
      .select("push_enabled")
      .eq("organization_id", notification.organization_id)
      .eq("user_id", notification.user_id)
      .maybeSingle();
    if (preferencesError) throw preferencesError;
    if (preferences?.push_enabled !== true) {
      return respond({ delivered: 0, skipped: true });
    }

    const { data: devices, error: devicesError } = await serviceClient
      .from("notification_devices")
      .select("id, token")
      .eq("user_id", notification.user_id);
    if (devicesError) throw devicesError;
    if (!devices?.length) return respond({ delivered: 0, skipped: true });

    const serviceAccount = JSON.parse(serviceAccountJson);
    const accessToken = await createGoogleAccessToken(serviceAccount);
    let delivered = 0;
    const retryableErrors: string[] = [];

    for (const device of devices) {
      const { data: previous, error: previousError } = await serviceClient
        .from("notification_push_deliveries")
        .select("status, attempts")
        .eq("notification_id", notification.id)
        .eq("device_id", device.id)
        .maybeSingle();
      if (previousError) throw previousError;
      if (previous?.status === "sent") continue;

      const attempt = (previous?.attempts ?? 0) + 1;
      const { error: deliveryUpsertError } = await serviceClient
        .from("notification_push_deliveries")
        .upsert(
          {
            notification_id: notification.id,
            device_id: device.id,
            status: "pending",
            attempts: attempt,
            last_error: null,
            updated_at: new Date().toISOString(),
          },
          { onConflict: "notification_id,device_id" },
        );
      if (deliveryUpsertError) throw deliveryUpsertError;

      const response = await fetch(
        `https://fcm.googleapis.com/v1/projects/${
          encodeURIComponent(serviceAccount.project_id)
        }/messages:send`,
        {
          method: "POST",
          headers: {
            Authorization: `Bearer ${accessToken}`,
            "Content-Type": "application/json",
          },
          body: JSON.stringify({
            message: {
              token: device.token,
              notification: {
                title: notification.title,
                body: notification.body,
              },
              data: {
                notificationId: notification.id,
                organizationId: notification.organization_id,
                entityType: notification.entity_type,
                entityId: notification.entity_id ?? "",
              },
              android: { priority: "HIGH" },
            },
          }),
        },
      );
      const result = await response.json().catch(() => ({}));
      if (response.ok) {
        delivered++;
        const { error } = await serviceClient
          .from("notification_push_deliveries")
          .update({
            status: "sent",
            last_error: null,
            updated_at: new Date().toISOString(),
          })
          .eq("notification_id", notification.id)
          .eq("device_id", device.id);
        if (error) throw error;
        continue;
      }

      const fcmError = result?.error;
      const errorCode = String(fcmError?.details?.[0]?.errorCode ?? "");
      const errorMessage = String(fcmError?.message ?? "FCM delivery failed.");
      const isUnregistered = errorCode === "UNREGISTERED" ||
        errorMessage.toLowerCase().includes(
          "registration token is not a valid",
        );
      if (isUnregistered) {
        const { error } = await serviceClient
          .from("notification_devices")
          .delete()
          .eq("id", device.id);
        if (error) throw error;
      } else {
        retryableErrors.push(errorMessage);
        const { error } = await serviceClient
          .from("notification_push_deliveries")
          .update({
            status: "failed",
            last_error: errorMessage.slice(0, 1000),
            updated_at: new Date().toISOString(),
          })
          .eq("notification_id", notification.id)
          .eq("device_id", device.id);
        if (error) throw error;
      }
    }

    if (retryableErrors.length) {
      console.error("Some push deliveries failed:", retryableErrors);
      return respond({
        delivered,
        failed: retryableErrors.length,
      }, 502);
    }
    return respond({ delivered });
  } catch (error) {
    console.error("Push notification delivery failed:", error);
    return respond(
      {
        error: error instanceof Error ? error.message : "Push delivery failed.",
      },
      500,
    );
  }
});

async function createGoogleAccessToken(serviceAccount: {
  client_email?: string;
  private_key?: string;
  token_uri?: string;
}) {
  const email = serviceAccount.client_email;
  const privateKeyPem = serviceAccount.private_key?.replace(/\\n/g, "\n");
  const tokenUrl = serviceAccount.token_uri ||
    "https://oauth2.googleapis.com/token";
  if (!email || !privateKeyPem) {
    throw new Error("The FCM service account JSON is missing its signing key.");
  }

  const privateKey = await importPKCS8(privateKeyPem, "RS256");
  const assertion = await new SignJWT({
    scope: "https://www.googleapis.com/auth/firebase.messaging",
  })
    .setProtectedHeader({ alg: "RS256", typ: "JWT" })
    .setIssuer(email)
    .setSubject(email)
    .setAudience(tokenUrl)
    .setIssuedAt()
    .setExpirationTime("1h")
    .sign(privateKey);

  const tokenResponse = await fetch(tokenUrl, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion,
    }),
  });
  const tokenData = await tokenResponse.json();
  if (!tokenResponse.ok || !tokenData.access_token) {
    throw new Error(
      `Could not authorize with Google FCM: ${
        tokenData.error_description ?? tokenData.error ?? tokenResponse.status
      }`,
    );
  }
  return tokenData.access_token as string;
}
