import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2";

type UnspecifiedSchemaClient = SupabaseClient<
  any,
  "public",
  "public",
  any,
  any
>;

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const allowedRoles = new Set(["admin", "approver", "cashier", "employee"]);

function respond(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function errorMessage(error: unknown) {
  return error instanceof Error ? error.message : "Unexpected server error.";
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
    console.error("Member management function is missing Supabase secrets.");
    return respond({ error: "Member management is not configured." }, 500);
  }

  const token = authorization.slice("Bearer ".length);
  const actorClient = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const serviceClient = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  try {
    const {
      data: { user: actor },
      error: actorError,
    } = await actorClient.auth.getUser(token);
    if (actorError || !actor) {
      return respond({ error: "Your session is invalid or has expired." }, 401);
    }

    const body = await request.json();
    const organizationId = String(body.organizationId ?? "").trim();
    const action = String(body.action ?? "").trim();
    if (!organizationId) {
      return respond({ error: "An organization is required." }, 400);
    }

    const { data: membership, error: membershipError } = await serviceClient
      .from("organization_members")
      .select("user_id, is_active")
      .eq("organization_id", organizationId)
      .eq("user_id", actor.id)
      .eq("is_active", true)
      .maybeSingle();
    if (membershipError) throw membershipError;
    if (!membership) {
      return respond(
        { error: "Active organization membership is required." },
        403,
      );
    }

    const { data: actorRoles, error: roleError } = await serviceClient
      .from("organization_member_roles")
      .select("role")
      .eq("organization_id", organizationId)
      .eq("user_id", actor.id);
    if (roleError) throw roleError;
    if (!(actorRoles ?? []).some((row) => row.role === "admin")) {
      return respond(
        { error: "Only an organization administrator can manage members." },
        403,
      );
    }

    if (action === "list") {
      return respond(await listMembers(serviceClient, organizationId));
    }

    if (action === "invite") {
      const email = normalizeEmail(body.email);
      const { firstName, lastName, username } = normalizeMemberProfile(body);
      const roles = normalizeRoles(body.roles);
      const target = await findOrCreateUser(
        serviceClient,
        email,
        firstName,
        lastName,
        username,
      );
      const { error } = await actorClient.rpc(
        "manage_organization_member_profile",
        {
          p_organization_id: organizationId,
          p_member_id: target.id,
          p_first_name: firstName,
          p_last_name: lastName,
          p_username: username,
          p_roles: roles,
          p_is_active: true,
        },
      );
      if (error) {
        console.error("Could not add user to organization:", error);
        if (target.created) {
          const { error: deleteError } = await serviceClient.auth.admin
            .deleteUser(target.id);
          if (deleteError) {
            console.error(
              "Could not remove the account after membership creation failed:",
              deleteError,
            );
          }
        }
        const usernameConflict = error.message.toLowerCase().includes(
          "username",
        );
        return respond({
          error: usernameConflict
            ? "That username is already in use."
            : "The account was created or found, but organization access could not be saved. Ask an administrator to retry.",
        }, usernameConflict ? 409 : 500);
      }
      return respond({
        success: true,
        accountCreated: target.created,
        temporaryPassword: target.temporaryPassword ?? null,
      });
    }

    if (action === "update") {
      const memberId = String(body.memberId ?? "").trim();
      const email = normalizeEmail(body.email);
      const { firstName, lastName, username } = normalizeMemberProfile(body);
      const roles = normalizeRoles(body.roles);
      const isActive = body.isActive === true;
      if (!memberId) {
        return respond({ error: "A member is required." }, 400);
      }

      const { data: targetMembership, error: targetError } = await serviceClient
        .from("organization_members")
        .select("user_id")
        .eq("organization_id", organizationId)
        .eq("user_id", memberId)
        .maybeSingle();
      if (targetError) throw targetError;
      if (!targetMembership) {
        return respond(
          { error: "The member is not in this organization." },
          404,
        );
      }

      const { data: currentAuthUser, error: currentUserError } =
        await serviceClient.auth.admin.getUserById(memberId);
      if (currentUserError) throw currentUserError;
      const { error } = await actorClient.rpc(
        "manage_organization_member_profile",
        {
          p_organization_id: organizationId,
          p_member_id: memberId,
          p_first_name: firstName,
          p_last_name: lastName,
          p_username: username,
          p_roles: roles,
          p_is_active: isActive,
        },
      );
      if (error) throw error;

      const emailChanged =
        (currentAuthUser.user.email ?? "").toLowerCase() !== email;
      const { error: authUpdateError } = await serviceClient.auth.admin
        .updateUserById(memberId, {
          ...(emailChanged ? { email, email_confirm: true } : {}),
          user_metadata: {
            ...currentAuthUser.user.user_metadata,
            full_name: memberFullName(firstName, lastName),
            first_name: firstName,
            last_name: lastName,
            username,
          },
        });
      if (authUpdateError) {
        console.error(
          "Organization membership was updated but Auth profile update failed:",
          authUpdateError,
        );
        return respond({
          error:
            "Organization access and name were updated, but the Auth email could not be changed. Retry the email update.",
        }, 502);
      }
      return respond({ success: true });
    }

    if (action === "resetPassword") {
      const memberId = String(body.memberId ?? "").trim();
      if (!memberId) {
        return respond({ error: "A member is required." }, 400);
      }

      const { data: targetMembership, error: targetError } = await serviceClient
        .from("organization_members")
        .select("user_id")
        .eq("organization_id", organizationId)
        .eq("user_id", memberId)
        .maybeSingle();
      if (targetError) throw targetError;
      if (!targetMembership) {
        return respond(
          { error: "The member is not in this organization." },
          404,
        );
      }

      const { data: currentAuthUser, error: currentUserError } =
        await serviceClient.auth.admin.getUserById(memberId);
      if (currentUserError) throw currentUserError;
      const temporaryPassword = generateTemporaryPassword();
      const { error: resetError } = await serviceClient.auth.admin
        .updateUserById(memberId, {
          password: temporaryPassword,
          email_confirm: true,
          app_metadata: {
            ...currentAuthUser.user.app_metadata,
            must_change_password: true,
          },
        });
      if (resetError) throw resetError;

      return respond({ success: true, temporaryPassword });
    }

    return respond({ error: "Unsupported member action." }, 400);
  } catch (error) {
    console.error("Member management failed:", error);
    return respond({ error: errorMessage(error) }, 500);
  }
});

async function listMembers(
  client: UnspecifiedSchemaClient,
  organizationId: string,
) {
  const { data: memberships, error: membershipError } = await client
    .from("organization_members")
    .select("user_id, is_active, created_at")
    .eq("organization_id", organizationId)
    .order("created_at", { ascending: true });
  if (membershipError) throw membershipError;
  if (!memberships?.length) return { members: [] };

  const ids = memberships.map((row) => row.user_id);
  const [
    { data: profiles, error: profileError },
    { data: roles, error: rolesError },
  ] = await Promise.all([
    client
      .from("profiles")
      .select("id, full_name, first_name, last_name, username")
      .in("id", ids),
    client
      .from("organization_member_roles")
      .select("user_id, role")
      .eq("organization_id", organizationId)
      .in("user_id", ids),
  ]);
  if (profileError) throw profileError;
  if (rolesError) throw rolesError;

  const usersById = new Map<string, { email: string | null }>();
  for (let page = 1;; page++) {
    const { data, error } = await client.auth.admin.listUsers({
      page,
      perPage: 1000,
    });
    if (error) throw error;
    for (const user of data.users) {
      if (ids.includes(user.id)) {
        usersById.set(user.id, { email: user.email ?? null });
      }
    }
    if (data.users.length < 1000 || usersById.size === ids.length) break;
  }

  const profileById = new Map(
    (profiles ?? []).map((profile) => [profile.id, profile]),
  );
  const rolesById = new Map<string, string[]>();
  for (const row of roles ?? []) {
    const assigned = rolesById.get(row.user_id) ?? [];
    assigned.push(row.role);
    rolesById.set(row.user_id, assigned);
  }

  return {
    members: memberships.map((membership) => {
      const profile = profileById.get(membership.user_id);
      return {
        userId: membership.user_id,
        fullName: profile?.full_name ?? "User",
        firstName: profile?.first_name ?? "",
        lastName: profile?.last_name ?? "",
        username: profile?.username ?? "",
        email: usersById.get(membership.user_id)?.email ?? "",
        roles: rolesById.get(membership.user_id) ?? [],
        isActive: membership.is_active,
        createdAt: membership.created_at,
      };
    }),
  };
}

function normalizeEmail(value: unknown) {
  const email = String(value ?? "").trim().toLowerCase();
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
    throw new Error("Enter a valid email address.");
  }
  return email;
}

function normalizeMemberProfile(value: Record<string, unknown>) {
  const firstName = String(value.firstName ?? "").trim();
  const lastName = String(value.lastName ?? "").trim();
  const username = String(value.username ?? "").trim().toLowerCase();
  if (
    !firstName ||
    firstName.length > 60 ||
    !lastName ||
    lastName.length > 60 ||
    memberFullName(firstName, lastName).length > 120
  ) {
    throw new Error(
      "Enter first and last names of 1-60 characters (120 combined maximum).",
    );
  }
  if (!/^[a-z0-9._-]{3,30}$/.test(username)) {
    throw new Error(
      "Use a username of 3-30 characters with letters, numbers, dots, underscores, or hyphens.",
    );
  }
  return { firstName, lastName, username };
}

function memberFullName(firstName: string, lastName: string) {
  return [firstName, lastName].filter(Boolean).join(" ");
}

function normalizeRoles(value: unknown) {
  if (!Array.isArray(value)) {
    throw new Error("Assign at least one valid organization role.");
  }
  const roles = [...new Set(value.map((item) => String(item)))];
  if (!roles.length || roles.some((role) => !allowedRoles.has(role))) {
    throw new Error("Assign at least one valid organization role.");
  }
  return roles;
}

async function findOrCreateUser(
  client: UnspecifiedSchemaClient,
  email: string,
  firstName: string,
  lastName: string,
  username: string,
) {
  for (let page = 1;; page++) {
    const { data, error } = await client.auth.admin.listUsers({
      page,
      perPage: 1000,
    });
    if (error) throw error;
    const existing = data.users.find(
      (user) => (user.email ?? "").toLowerCase() === email,
    );
    if (existing) {
      return { id: existing.id, created: false, temporaryPassword: null };
    }
    if (data.users.length < 1000) break;
  }

  const temporaryPassword = generateTemporaryPassword();
  const fullName = memberFullName(firstName, lastName);
  const { data, error } = await client.auth.admin.createUser({
    email,
    password: temporaryPassword,
    email_confirm: true,
    user_metadata: {
      full_name: fullName,
      first_name: firstName,
      last_name: lastName,
      username,
    },
    app_metadata: { must_change_password: true },
  });
  if (error) throw error;
  if (!data.user) throw new Error("Supabase did not return the new user.");
  return { id: data.user.id, created: true, temporaryPassword };
}

function generateTemporaryPassword() {
  const alphabet =
    "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789!@#$%_-";
  const maxByte = Math.floor(256 / alphabet.length) * alphabet.length;
  let password = "";
  while (password.length < 24) {
    const bytes = crypto.getRandomValues(new Uint8Array(32));
    for (const byte of bytes) {
      if (byte >= maxByte) continue;
      password += alphabet[byte % alphabet.length];
      if (password.length === 24) break;
    }
  }
  return password;
}
