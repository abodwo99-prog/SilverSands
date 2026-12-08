// ============================================================
// Ora Soft Services — Admin Users Edge Function
// ------------------------------------------------------------
// بيسمح للإدارة (role = admin) بس بإضافة أو حذف مستخدمين فعليًا.
// طريقة التركيب: زي بالظبط ai-assistant:
// 1) Supabase → Edge Functions → Create a new function
// 2) الاسم بالظبط: admin-users
// 3) الصق الكود ده كامل
// 4) Deploy
// (مش محتاج أي Secret إضافي — المفتاح السري بتاع الأدمن متاح تلقائيًا
//  جوه كل Edge Function باسم SUPABASE_SERVICE_ROLE_KEY)
// ============================================================

import { createClient } from 'npm:@supabase/supabase-js@2';

Deno.serve(async (req) => {
  const corsHeaders = {
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  };
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });

  try {
    const SUPABASE_URL = Deno.env.get('SUPABASE_URL');
    const SERVICE_KEY = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
    const authHeader = req.headers.get('Authorization') || '';
    const callerToken = authHeader.replace('Bearer ', '');

    // 1) تحقق من هوية الشخص اللي بيطلب، وإنه فعلاً "إدارة"
    const anonClient = createClient(SUPABASE_URL, Deno.env.get('SUPABASE_ANON_KEY'), {
      global: { headers: { Authorization: authHeader } },
    });
    const { data: userData, error: userErr } = await anonClient.auth.getUser(callerToken);
    if (userErr || !userData?.user) {
      return json({ error: 'Unauthorized' }, 401, corsHeaders);
    }
    const { data: profile } = await anonClient.from('profiles').select('role').eq('id', userData.user.id).maybeSingle();
    if (!profile || profile.role !== 'admin') {
      return json({ error: 'Admins only' }, 403, corsHeaders);
    }

    // 2) نفّذ العملية المطلوبة باستخدام صلاحيات الأدمن الكاملة
    const admin = createClient(SUPABASE_URL, SERVICE_KEY);
    const body = await req.json();

    if (body.action === 'create') {
      const { email, password, full_name, role, shift, supervisor_type, allowed_locations } = body;
      if (!email || !password || !full_name) return json({ error: 'بيانات ناقصة' }, 400, corsHeaders);

      const { data: created, error: createErr } = await admin.auth.admin.createUser({
        email, password, email_confirm: true, user_metadata: { full_name },
      });
      if (createErr) return json({ error: createErr.message }, 400, corsHeaders);

      // حدّث بيانات البروفايل بالدور والصلاحيات المطلوبة (الـ trigger بيعمل صف افتراضي، إحنا بنظبطه)
      await admin.from('profiles').update({
        role: role || 'supervisor',
        shift: shift || 'both',
        supervisor_type: supervisor_type || 'housekeeping',
        allowed_locations: allowed_locations || [],
      }).eq('id', created.user.id);

      return json({ ok: true, id: created.user.id }, 200, corsHeaders);
    }

    if (body.action === 'delete') {
      const { user_id } = body;
      if (!user_id) return json({ error: 'user_id مطلوب' }, 400, corsHeaders);
      if (user_id === userData.user.id) return json({ error: 'مينفعش تحذف حسابك أنت' }, 400, corsHeaders);
      const { error: delErr } = await admin.auth.admin.deleteUser(user_id);
      if (delErr) return json({ error: delErr.message }, 400, corsHeaders);
      return json({ ok: true }, 200, corsHeaders);
    }

    return json({ error: 'action غير معروف' }, 400, corsHeaders);
  } catch (e) {
    return json({ error: String(e) }, 500, corsHeaders);
  }
});

function json(obj, status, corsHeaders) {
  return new Response(JSON.stringify(obj), { status, headers: { ...corsHeaders, 'Content-Type': 'application/json' } });
}