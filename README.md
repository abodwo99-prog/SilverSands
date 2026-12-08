# Silversands — Ora Soft Services Operations

## ترتيب الإعداد (مشروع Supabase: ipxouxitkclfmkqpizms)
1. SQL Editor، كل ملف كامل بالترتيب: `01_schema` ← `02_functions_triggers` ← `03_rls_policies` ← `04_realtime_and_cron` ← `06_grants` ← `05_push_trigger`.
   لو 04 طلّع خطأ pg_cron/pg_net: فعّلهم من Database → Extensions وشغّله تاني.
2. Authentication → Users: أول مستخدم = admin تلقائي.
3. Edge Functions: انشر `qr-auth` (اقفل Verify JWT) و`admin-users` و`daily-report` و`send-push` (Verify JWT شغّال).
4. Edge Functions → Secrets: القيم في ملف الـ VAPID المنفصل (متترفعش على GitHub).
5. GitHub: ريبو جديد ← ارفع كل الملفات ← Settings → Pages → `main` / root.

متعملش Database Webhook للإشعارات: الملف 05 بيقوم بالدور ده.

## مؤجل
- الـ RFP: محتاج قوالب docx وأسماء مشاريع Silversands.
