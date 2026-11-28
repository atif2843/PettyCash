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

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !anonKey || !serviceRoleKey) {
    console.error("Username sign-in is missing Supabase secrets.");
    return respond({ error: "Username sign-in is not configured." }, 500);
  }

  try {
    const body = await request.json();
    const username = String(body.username ?? "").trim().toLowerCase();
    const password = typeof body.password === "string" ? body.password : "";
    if (!/^[a-z0-9._-]{3,30}$/.test(username) || !password) {
      return respond({ error: "Invalid username or password." }, 401);
    }

    const serviceClient = createClient(supabaseUrl, serviceRoleKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: profile, error: profileError } = await serviceClient
      .from("profiles")
      .select("id")
      .eq("username", username)
      .maybeSingle();
    if (profileError) throw profileError;
    if (!profile) {
      return respond({ error: "Invalid username or password." }, 401);
    }

    const { data: userResult, error: userError } = await serviceClient.auth
      .admin.getUserById(profile.id);
    if (userError) throw userError;
    const email = userResult.user.email;
    if (!email) {
      return respond({ error: "Invalid username or password." }, 401);
    }

    const authResponse = await fetch(
      `${supabaseUrl}/auth/v1/token?grant_type=password`,
      {
        method: "POST",
        headers: {
          apikey: anonKey,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({ email, password }),
      },
    );
    if (!authResponse.ok) {
      return respond({ error: "Invalid username or password." }, 401);
    }

    const session = await authResponse.json();
    if (typeof session.refresh_token !== "string") {
      console.error("Username sign-in did not return a refresh token.");
      return respond({ error: "Unable to complete sign-in." }, 502);
    }

    return respond({ refreshToken: session.refresh_token });
  } catch (error) {
    console.error("Username sign-in failed:", error);
    return respond({ error: "Unable to complete sign-in." }, 500);
  }
});
