import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json",
};

function json(status: number, body: Record<string, unknown>) {
  return new Response(JSON.stringify(body), { status, headers: corsHeaders });
}

function makeTemporaryPassword() {
  const lower = "abcdefghijkmnopqrstuvwxyz";
  const upper = "ABCDEFGHJKLMNPQRSTUVWXYZ";
  const digits = "23456789";
  const symbols = "!@#$%&*+-_?";
  const all = lower + upper + digits + symbols;
  const pick = (chars: string) => {
    const value = new Uint32Array(1);
    crypto.getRandomValues(value);
    return chars[value[0] % chars.length];
  };
  const chars = [pick(lower), pick(upper), pick(digits), pick(symbols)];
  while (chars.length < 20) chars.push(pick(all));
  for (let i = chars.length - 1; i > 0; i--) {
    const value = new Uint32Array(1);
    crypto.getRandomValues(value);
    const j = value[0] % (i + 1);
    [chars[i], chars[j]] = [chars[j], chars[i]];
  }
  return chars.join("");
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (request.method !== "POST") return json(405, { error: "Method not allowed" });

  const token = (request.headers.get("Authorization") || "").match(/^Bearer\s+(.+)$/i)?.[1];
  if (!token) return json(401, { error: "Sign in as a Super Admin first." });

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !serviceRoleKey) return json(500, { error: "Account service is not configured." });

  const adminClient = createClient(supabaseUrl, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  try {
    const { data: authResult, error: authError } = await adminClient.auth.getUser(token);
    if (authError || !authResult.user) return json(401, { error: "Your session is invalid or expired. Sign in again." });

    const { data: caller, error: callerError } = await adminClient
      .from("wfms_profiles")
      .select("role,active")
      .eq("user_id", authResult.user.id)
      .maybeSingle();
    if (callerError) throw callerError;
    if (!caller || caller.role !== "Super Admin" || caller.active !== true) {
      return json(403, { error: "Only an active Super Admin can manage accounts." });
    }

    let body: Record<string, unknown>;
    try { body = await request.json(); }
    catch { return json(400, { error: "Invalid request body." }); }
    if (!body || typeof body !== "object" || Array.isArray(body)) {
      return json(400, { error: "Invalid request body." });
    }

    const targetUserId = String(body.user_id || "").trim();
    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(targetUserId)) {
      return json(400, { error: "Select a valid account." });
    }

    const { data: target, error: targetError } = await adminClient
      .from("wfms_profiles")
      .select("user_id,username,role,active")
      .eq("user_id", targetUserId)
      .maybeSingle();
    if (targetError) throw targetError;
    if (!target) return json(404, { error: "That WFMS account was not found." });

    const action = String(body.action || "");
    if (action === "set-active") {
      if (typeof body.active !== "boolean") return json(400, { error: "Choose a valid account status." });
      if (targetUserId === authResult.user.id && body.active === false) {
        return json(400, { error: "You cannot deactivate the account you are currently using." });
      }
      if (target.role === "Super Admin" && target.active && body.active === false) {
        const { count, error: countError } = await adminClient
          .from("wfms_profiles")
          .select("user_id", { count: "exact", head: true })
          .eq("role", "Super Admin")
          .eq("active", true);
        if (countError) throw countError;
        if ((count || 0) <= 1) {
          return json(400, { error: "Create or activate another Super Admin before deactivating the last active one." });
        }
      }

      const { data: updated, error: updateError } = await adminClient
        .from("wfms_profiles")
        .update({ active: body.active })
        .eq("user_id", targetUserId)
        .select("user_id,username,active")
        .single();
      if (updateError) throw updateError;
      return json(200, { user_id: updated.user_id, username: updated.username, active: updated.active });
    }

    if (action === "reset-password") {
      const { data: targetAuth, error: targetAuthError } = await adminClient.auth.admin.getUserById(targetUserId);
      if (targetAuthError || !targetAuth.user) throw targetAuthError || new Error("Could not load the account's Auth user.");

      const temporaryPassword = makeTemporaryPassword();
      const { error: passwordError } = await adminClient.auth.admin.updateUserById(targetUserId, {
        password: temporaryPassword,
        user_metadata: { ...targetAuth.user.user_metadata, must_change_password: true },
      });
      if (passwordError) throw passwordError;
      return json(200, { user_id: targetUserId, username: target.username, temporary_password: temporaryPassword });
    }

    return json(400, { error: "Choose a supported account action." });
  } catch (error) {
    return json(500, { error: error instanceof Error ? error.message : "Account management failed." });
  }
});
