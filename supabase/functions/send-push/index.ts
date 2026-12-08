// Supabase Edge Function: send-push
// بتبعت Web Push لأجهزة الشخص المعني أول ما يتضاف صف في جدول public.notifications.
//
// الإعداد (مرة واحدة):
// 1) توليد مفاتيح VAPID:   npx web-push generate-vapid-keys
// 2) Supabase > Edge Functions > Secrets:
//      VAPID_PUBLIC_KEY   = المفتاح العام
//      VAPID_PRIVATE_KEY  = المفتاح الخاص
//      VAPID_SUBJECT      = mailto:you@example.com
// 3) نشر الدالة:          supabase functions deploy send-push
// 4) Supabase > Database > Webhooks > Create:
//      Table: notifications — Events: Insert — Type: Supabase Edge Functions — Function: send-push
// 5) حطّ المفتاح العام نفسه في index.html (الثابت VAPID_PUBLIC_KEY) وارفع sw.js جنب index.html.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import webpush from "npm:web-push@3.6.7";

Deno.serve(async (req) => {
  try {
    const payload = await req.json();
    const rec = payload?.record;
    if (payload?.type !== "INSERT" || payload?.table !== "notifications" || !rec?.user_id) {
      return new Response("ignored", { status: 200 });
    }

    webpush.setVapidDetails(
      Deno.env.get("VAPID_SUBJECT") ?? "mailto:admin@example.com",
      Deno.env.get("VAPID_PUBLIC_KEY")!,
      Deno.env.get("VAPID_PRIVATE_KEY")!,
    );

    const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
      auth: { persistSession: false },
    });
    const { data: subs } = await admin.from("push_subscriptions").select("*").eq("user_id", rec.user_id);

    const body = JSON.stringify({
      title: rec.title, body: rec.body ?? "", tab: rec.tab ?? null, kind: rec.kind ?? null, tag: "ntf-" + rec.id,
    });

    let sent = 0;
    for (const s of subs ?? []) {
      try {
        await webpush.sendNotification({ endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } }, body, { TTL: 3600 });
        sent++;
      } catch (e) {
        // الاشتراك انتهى أو اتلغى: نمسحه
        if (e?.statusCode === 404 || e?.statusCode === 410) await admin.from("push_subscriptions").delete().eq("id", s.id);
        else console.error("push error", e?.statusCode, e?.body);
      }
    }
    return new Response(JSON.stringify({ sent }), { headers: { "Content-Type": "application/json" } });
  } catch (e) {
    console.error(e);
    return new Response(String(e?.message ?? e), { status: 500 });
  }
});