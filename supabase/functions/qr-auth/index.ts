// Supabase Edge Function: qr-auth
// Deploy with JWT verification OFF (login is called before the user has a session):
//   supabase functions deploy qr-auth --no-verify-jwt
// Admin actions (list/generate/revoke) verify the caller manually below.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (b: unknown, s = 200) =>
  new Response(JSON.stringify(b), { status: s, headers: { ...cors, "Content-Type": "application/json" } });

const randomToken = () => {
  const bytes = crypto.getRandomValues(new Uint8Array(32));
  return Array.from(bytes).map((b) => b.toString(16).padStart(2, "0")).join("");
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    const admin = createClient(
      Deno.env.get("SUPABASE_URL")!,
      Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
      { auth: { persistSession: false } },
    );
    const body = await req.json().catch(() => ({}));
    const action = body.action;

    // ---------- login (public) ----------
    if (action === "login") {
      const token = String(body.token || "");
      if (!/^[a-f0-9]{64}$/.test(token)) return json({ error: "كود غير صالح" }, 400);

      const { data: row } = await admin.from("user_qr_tokens").select("user_id").eq("token", token).maybeSingle();
      if (!row) return json({ error: "الكود غير صالح أو تم إلغاؤه" }, 401);

      const { data: prof } = await admin.from("profiles").select("active").eq("id", row.user_id).maybeSingle();
      if (!prof || prof.active === false) return json({ error: "الحساب موقوف، تواصل مع الإدارة" }, 403);

      const { data: u, error: ue } = await admin.auth.admin.getUserById(row.user_id);
      if (ue || !u?.user?.email) return json({ error: "تعذّر إيجاد الحساب" }, 500);

      const { data: link, error: le } = await admin.auth.admin.generateLink({ type: "magiclink", email: u.user.email });
      const hashed = link?.properties?.hashed_token;
      if (le || !hashed) return json({ error: "تعذّر إنشاء جلسة الدخول" }, 500);

      await admin.from("user_qr_tokens").update({ last_used_at: new Date().toISOString() }).eq("user_id", row.user_id);
      return json({ token_hash: hashed });
    }

    // ---------- admin actions: caller must be active admin/opm ----------
    const jwt = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
    const { data: cu } = await admin.auth.getUser(jwt);
    if (!cu?.user) return json({ error: "غير مصرح" }, 401);
    const { data: me } = await admin.from("profiles").select("role,active").eq("id", cu.user.id).maybeSingle();
    if (!me || me.active === false || !["admin", "opm"].includes(me.role)) return json({ error: "غير مصرح" }, 403);

    if (action === "list") {
      const { data, error } = await admin.from("user_qr_tokens").select("user_id,token,created_at,last_used_at");
      if (error) return json({ error: error.message }, 500);
      return json({ tokens: data || [] });
    }
    if (action === "generate") {
      const user_id = String(body.user_id || "");
      if (!user_id) return json({ error: "user_id مطلوب" }, 400);
      const token = randomToken();
      const created_at = new Date().toISOString();
      const { error } = await admin.from("user_qr_tokens").upsert(
        { user_id, token, created_at, last_used_at: null },
        { onConflict: "user_id" },
      );
      if (error) return json({ error: error.message }, 500);
      return json({ token, created_at });
    }
    if (action === "revoke") {
      const user_id = String(body.user_id || "");
      if (!user_id) return json({ error: "user_id مطلوب" }, 400);
      const { error } = await admin.from("user_qr_tokens").delete().eq("user_id", user_id);
      if (error) return json({ error: error.message }, 500);
      return json({ ok: true });
    }
    return json({ error: "action غير معروف" }, 400);
  } catch (e) {
    return json({ error: String((e as Error).message || e) }, 500);
  }
});