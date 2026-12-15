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
      .from("wfms_profiles").select("role,active").eq("user_id", authResult.user.id).maybeSingle();
    if (callerError) throw callerError;
    if (!caller || caller.role !== "Super Admin" || caller.active !== true) {
      return json(403, { error: "Only an active Super Admin can delete accounts." });
    }

    let body: Record<string, unknown>;
    try { body = await request.json(); }
    catch { return json(400, { error: "Invalid request body." }); }
    const targetUserId = String(body.user_id || "").trim();
    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(targetUserId)) {
      return json(400, { error: "Select a valid account to delete." });
    }
    if (targetUserId === authResult.user.id) return json(400, { error: "You cannot delete the account you are currently using." });

    const { data: target, error: targetError } = await adminClient
      .from("wfms_profiles").select("user_id,username,role,active").eq("user_id", targetUserId).maybeSingle();
    if (targetError) throw targetError;
    if (!target) return json(404, { error: "That WFMS account was not found." });

    if (target.role === "Super Admin" && target.active) {
      const { count, error: countError } = await adminClient
        .from("wfms_profiles").select("user_id", { count: "exact", head: true })
        .eq("role", "Super Admin").eq("active", true);
      if (countError) throw countError;
      if ((count || 0) <= 1) return json(400, { error: "Create or activate another Super Admin before deleting the last active one." });
    }

    const { error: deleteError } = await adminClient.auth.admin.deleteUser(targetUserId);
    if (deleteError) throw deleteError;
    return json(200, { deleted: true, user_id: targetUserId, username: target.username });
  } catch (error) {
    return json(500, { error: error instanceof Error ? error.message : "Account deletion failed." });
  }
});
