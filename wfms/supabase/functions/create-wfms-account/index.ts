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

function safeErrorInfo(error: unknown) {
  const value = error && typeof error === "object" ? error as Record<string, unknown> : {};
  const rawMessage = error instanceof Error
    ? error.message
    : typeof value.message === "string"
      ? value.message
      : typeof value.details === "string"
        ? value.details
        : typeof value.hint === "string"
          ? value.hint
          : String(error || "Unknown error");
  const message = rawMessage
    .replace(/[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/gi, "[email]")
    .replace(/(Key \([^)]+\)=)\([^)]+\)/gi, "$1([redacted])")
    .replace(/(password\s*[:=]\s*)[^\s,;]+/gi, "$1[redacted]");
  return {
    name: error instanceof Error ? error.name : "UnknownError",
    code: typeof value.code === "string" ? value.code : undefined,
    status: typeof value.status === "number" ? value.status : undefined,
    message: message.slice(0, 500),
  };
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

  const authorization = request.headers.get("Authorization") || "";
  const token = authorization.match(/^Bearer\s+(.+)$/i)?.[1];
  if (!token) return json(401, { error: "Sign in as a Super Admin first." });

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !serviceRoleKey) {
    console.error("create-wfms-account: missing runtime configuration", {
      hasSupabaseUrl: Boolean(supabaseUrl),
      hasServiceRoleKey: Boolean(serviceRoleKey),
    });
    return json(500, { error: "Account service is not configured." });
  }

  let stage = "initialize_admin_client";
  try {
    const adminClient = createClient(supabaseUrl, serviceRoleKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    });
    stage = "verify_caller_session";
    const { data: authResult, error: authError } = await adminClient.auth.getUser(token);
    if (authError || !authResult.user) return json(401, { error: "Your session is invalid or expired. Sign in again." });

    stage = "load_super_admin_profile";
    const { data: caller, error: callerError } = await adminClient
      .from("wfms_profiles")
      .select("role,active")
      .eq("user_id", authResult.user.id)
      .maybeSingle();
    if (callerError) throw callerError;
    if (!caller || caller.role !== "Super Admin" || caller.active !== true) {
      return json(403, { error: "Only an active Super Admin can create accounts." });
    }

    stage = "parse_request_body";
    let body: Record<string, unknown>;
    try { body = await request.json(); }
    catch { return json(400, { error: "Invalid request body." }); }

    const email = String(body.email || "").trim().toLowerCase();
    const username = String(body.username || "").trim().toLowerCase();
    const displayName = String(body.display_name || "").trim();
    const role = String(body.role || "");
    const employeeId = String(body.employee_id || "").trim();
    const allowedRoles = new Set(["Employee", "Staff", "Admin", "Super Admin"]);
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || email.length > 254) {
      return json(400, { error: "Enter a valid email address." });
    }
    if (!/^[a-z0-9][a-z0-9._-]{2,39}$/.test(username)) {
      return json(400, { error: "Username must be 3–40 characters and use letters, numbers, dot, underscore, or hyphen." });
    }
    if (!displayName || displayName.length > 120) return json(400, { error: "Enter a name up to 120 characters." });
    if (!allowedRoles.has(role)) return json(400, { error: "Choose a valid WFMS role." });
    if (role === "Employee" && !employeeId) return json(400, { error: "Link an employee account to an employee in the roster." });

    const rawAssigned = Array.isArray(body.staff_employee_ids) ? body.staff_employee_ids : [];
    const assignedIds = [...new Set(rawAssigned.map((id) => String(id).trim()).filter(Boolean))];
    if (role === "Staff" && assignedIds.length === 0) {
      return json(400, { error: "Choose at least one employee for this Staff account." });
    }

    stage = "check_username_duplicate";
    const { data: existingUsername, error: usernameError } = await adminClient
      .from("wfms_profiles").select("user_id").eq("username", username).maybeSingle();
    if (usernameError) throw usernameError;
    if (existingUsername) return json(409, { error: "That username is already in use." });
    stage = "check_email_duplicate";
    const { data: existingEmail, error: emailError } = await adminClient
      .from("wfms_profiles").select("user_id").ilike("email", email).maybeSingle();
    if (emailError) throw emailError;
    if (existingEmail) return json(409, { error: "That email is already linked to a WFMS account." });

    const temporaryPassword = makeTemporaryPassword();
    stage = "create_auth_user";
    const { data: created, error: createError } = await adminClient.auth.admin.createUser({
      email,
      password: temporaryPassword,
      email_confirm: true,
      user_metadata: { username, display_name: displayName, must_change_password: true },
    });
    if (createError || !created.user) return json(400, { error: createError?.message || "Could not create the Supabase Auth user." });

    const userId = created.user.id;
    stage = "insert_wfms_profile";
    const { error: profileError } = await adminClient.from("wfms_profiles").insert({
      user_id: userId,
      username,
      email,
      display_name: displayName,
      role,
      employee_id: role === "Employee" ? employeeId : null,
      active: true,
    });
    if (profileError) {
      await adminClient.auth.admin.deleteUser(userId);
      return json(400, { error: profileError.message || "Could not create the WFMS profile." });
    }

    if (role === "Staff") {
      stage = "insert_staff_assignments";
      const { error: assignmentError } = await adminClient.from("wfms_staff_assignments").insert(
        assignedIds.map((assignedId) => ({ staff_user_id: userId, employee_id: assignedId })),
      );
      if (assignmentError) {
        await adminClient.from("wfms_profiles").delete().eq("user_id", userId);
        await adminClient.auth.admin.deleteUser(userId);
        return json(400, { error: assignmentError.message || "Could not save Staff employee assignments." });
      }
    }

    return json(201, {
      user_id: userId,
      username,
      email,
      display_name: displayName,
      role,
      employee_id: role === "Employee" ? employeeId : null,
      active: true,
      temporary_password: temporaryPassword,
    });
  } catch (error) {
    const errorInfo = safeErrorInfo(error);
    console.error("create-wfms-account: request failed", { stage, ...errorInfo });
    return json(500, { error: errorInfo.message || "Account creation failed." });
  }
});
