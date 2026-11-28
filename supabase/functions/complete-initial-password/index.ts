import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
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

  const authorization = request.headers.get("Authorization");
  if (!authorization?.startsWith("Bearer ")) {
    return respond({ error: "Authentication is required." }, 401);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !anonKey || !serviceRoleKey) {
    console.error("Initial password function is missing Supabase secrets.");
    return respond({ error: "Password changes are not configured." }, 500);
  }

  const actorClient = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false },
  });

  try {
    const token = authorization.slice("Bearer ".length);
    const {
      data: { user: actor },
      error: actorError,
    } = await actorClient.auth.getUser(token);
    if (actorError || !actor) {
      return respond({ error: "Your session is invalid or has expired." }, 401);
    }

    if (actor.app_metadata?.must_change_password !== true) {
      return respond(
        { error: "This account does not require an initial password change." },
        403,
      );
    }

    const body = await request.json();
    const password = typeof body.password === "string" ? body.password : "";
    if (
      password.length < 12 ||
      !/[A-Z]/.test(password) ||
      !/[a-z]/.test(password) ||
      !/[0-9]/.test(password) ||
      !/[^A-Za-z0-9]/.test(password)
    ) {
      return respond({
        error:
          "Use 12 or more characters with uppercase, lowercase, a number, and a symbol.",
      }, 400);
    }

    const serviceClient = createClient(supabaseUrl, serviceRoleKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { error: updateError } = await serviceClient.auth.admin
      .updateUserById(actor.id, {
        password,
        app_metadata: {
          ...actor.app_metadata,
          must_change_password: false,
        },
      });
    if (updateError) {
      console.error("Could not complete the initial password change.");
      return respond({ error: updateError.message }, 400);
    }

    return respond({ success: true });
  } catch (error) {
    console.error("Initial password change failed:", error);
    return respond(
      {
        error: error instanceof Error
          ? error.message
          : "Password change failed.",
      },
      500,
    );
  }
});
