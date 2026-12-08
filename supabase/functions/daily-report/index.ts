// Supabase Edge Function: daily-report
// Builds the operations report on demand (admin / opm only) and saves it in daily_reports.
// No schedule and no email provider are needed: the app shares the report file from the phone.
// v2 (2026-11): pest scheduled work, side services, client-violation counts, supplier changes (only if any),
//               zones info, identity-verification numbers (only if a call happened), facade + waste as completed tasks + latest status,
//               morning attendees are not shown absent in the evening.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-cron-secret",
};
const json = (o: unknown, status = 200) =>
  new Response(JSON.stringify(o), { status, headers: { ...cors, "Content-Type": "application/json" } });

const STATUS: Record<string, string> = {
  scheduled: "مجدولة", in_progress: "جاري العمل", completed: "تم الانتهاء",
  postponed: "تم التأجيل", incomplete: "لم يُنفذ", pending_review: "قيد المراجعة", cancelled: "تم الإلغاء",
};
const ORDER_TYPE: Record<string, string> = {
  soft_cleaning: "Soft Cleaning", deep_cleaning: "Deep Cleaning", facade_cleaning: "Early Façade Cleaning",
};
const PEST_TYPE: Record<string, string> = {
  full_service: "خدمة كاملة", inspection: "معاينة", flying_spray: "رش طائر",
  crawling_spray: "رش زاحف", specialized_spray: "رش متخصص", rodent_control: "مكافحة قوارض",
};
const SS_TYPE: Record<string, string> = { integrated: "Integrated", modifications: "Modifications" };
const SHIFT_AR: Record<string, string> = { morning: "صباحي", evening: "مسائي" };

function esc(v: unknown): string {
  return String(v ?? "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
}

function cairoNow() {
  const parts = new Intl.DateTimeFormat("en-GB", {
    timeZone: "Africa/Cairo", year: "numeric", month: "2-digit", day: "2-digit",
    hour: "2-digit", minute: "2-digit", hour12: false,
  }).formatToParts(new Date());
  const g = (t: string) => parts.find((p) => p.type === t)!.value;
  const hh = (parseInt(g("hour"), 10) % 24);
  const mm = parseInt(g("minute"), 10);
  return { date: `${g("year")}-${g("month")}-${g("day")}`, minutes: hh * 60 + mm, hm: `${String(hh).padStart(2, "0")}:${String(mm).padStart(2, "0")}` };
}

function fmt12(t: string | null | undefined): string {
  if (!t) return "-";
  const m = String(t).match(/^(\d{1,2}):(\d{2})/);
  if (!m) return String(t);
  let h = parseInt(m[1], 10); const ap = h >= 12 ? "م" : "ص";
  h = h % 12; if (h === 0) h = 12;
  return `${h}:${m[2]} ${ap}`;
}

// ---------- html helpers ----------
const TH = "border:1px solid #bbb;padding:5px 7px;background:#eef3ec;font-size:12px;text-align:right;";
const TD = "border:1px solid #ccc;padding:5px 7px;font-size:12px;text-align:right;vertical-align:top;";
function table(headers: string[], rows: string[][]): string {
  if (!rows.length) return `<div style="font-size:12px;color:#777;margin:4px 0 10px;">لا توجد سجلات.</div>`;
  return `<table style="border-collapse:collapse;width:100%;margin:6px 0 12px;"><thead><tr>${headers.map((h) => `<th style="${TH}">${esc(h)}</th>`).join("")}</tr></thead><tbody>${
    rows.map((r) => `<tr>${r.map((c) => `<td style="${TD}">${c}</td>`).join("")}</tr>`).join("")
  }</tbody></table>`;
}
const h2 = (t: string) => `<h2 style="margin:22px 0 6px;padding:6px 10px;background:#eef3ec;border-right:5px solid #549C42;font-size:16px;">${esc(t)}</h2>`;
const h3 = (t: string) => `<h3 style="margin:12px 0 4px;font-size:14px;color:#2d5a22;">${esc(t)}</h3>`;
function summary(rows: { status?: string }[]): string {
  const total = rows.length;
  const c = (s: string) => rows.filter((r) => r.status === s).length;
  const canc = c("cancelled");
  return `<div style="font-size:12px;margin:2px 0 4px;">الإجمالي: <b>${total}</b> · منجزة: <b>${c("completed")}</b> · جاري: <b>${c("in_progress")}</b> · مجدولة: <b>${c("scheduled")}</b> · مؤجلة: <b>${c("postponed")}</b>${canc ? ` · ملغاة: <b>${canc}</b>` : ""}</div>`;
}

// supervisor accounts are called "HK SV n" — the report must show the real person, never that label
const GENERIC_SV = /^\s*hk[\s_-]*sv[\s_-]*\d+\s*$/i;
const cleanName = (v: unknown) => { const t = String(v ?? "").trim(); return t && !GENERIC_SV.test(t) ? t : ""; };

// weekday used by pest_schedule_rows: Saturday = 0 ... Friday = 6
const psWeekdayOf = (ds: string) => (new Date(ds + "T00:00:00Z").getUTCDay() + 1) % 7;

// labels for the supplier-changes section
const SUP_TABLE: Record<string, string> = { suppliers: "مورد", supplier_kpi: "تقييم مورد", supplier_invoices: "فاتورة مورد" };
const ACTION_AR: Record<string, string> = { insert: "إضافة", update: "تعديل", delete: "حذف" };
const SUP_FIELD: Record<string, string> = {
  name: "الاسم", category: "التصنيف", service_description: "وصف الخدمة", budget: "الميزانية", amount: "المبلغ", discount: "الخصم",
  invoice_date: "تاريخ الفاتورة", status: "الحالة", paid_at: "تاريخ السداد", phase: "المرحلة", month: "الشهر", score: "الدرجة",
  overall_score: "الإجمالي", notes: "ملاحظات", company_name: "الشركة",
};
const SUP_HIDE = new Set(["id", "supplier_id", "created_by", "created_at", "items", "photo", "contract_photo", "has_photo", "has_contract"]);
const SUP_VAL: Record<string, Record<string, string>> = {
  status: { pending: "معلّقة", submitted: "اتقدّمت", paid: "اتدفعت" },
  category: { housekeeping: "نظافة", pest_control: "مكافحة حشرات", waste_mgt: "مخلفات", facade_cleaning: "واجهات", scent_diffusers: "معطرات", yd_operator: "YD" },
};

async function buildReport(sb: ReturnType<typeof createClient>, date: string, slotLabel: string, hm: string) {
  const now = cairoNow();
  // small, explicit column lists keep photos / heavy columns out of the function
  const q = async (table: string, f?: (b: any) => any, cols = "*") => {
    let b: any = sb.from(table).select(cols);
    if (f) b = f(b);
    const { data, error } = await b;
    if (error) { console.error(table, error.message); return [] as any[]; }
    return (data ?? []) as any[];
  };
  const dayBefore = new Date(new Date(date + "T00:00:00Z").getTime() - 86400000).toISOString();

  const [profiles, presence, zones, zoneTasks, zoneAssign, supAssign, lists, items, runs, deliveries, unitNotes, orders, pest, svcLists, svcItems, svcPresence,
    sideUnits, pestRows, pestDone, violations, supAudit, vSessions, vChecks, cardHolders] = await Promise.all([
    q("profiles"),
    q("daily_presence", (b) => b.eq("date", date)),
    q("hk_zones"),
    q("hk_zone_tasks"),
    q("hk_zone_assignments", (b) => b.eq("date", date)),
    q("hk_supervisor_assignments", (b) => b.eq("date", date)),
    q("task_lists"),
    q("task_items"),
    q("task_runs", (b) => b.eq("date", date), "id,date,list_id,status,supervisor_marked_done,assigned_to,verified_by,rework_count"),
    q("delivery_units", (b) => b.eq("date", date)),
    q("unit_notes", undefined, "id,delivery_unit_id"),
    q("paid_service_orders", (b) => b.eq("scheduled_date", date), "id,unit_code,order_type,scheduled_time,price,payment_status,status,approval_status,postpone_reason,opm_notes"),
    q("pest_control_requests", (b) => b.eq("scheduled_date", date), "id,unit_code,service_type,scheduled_time,price,payment_status,status,assigned_supervisor_id"),
    q("svc_lists"),
    q("svc_items"),
    q("svc_presence", (b) => b.eq("date", date)),
    q("side_service_units", (b) => b.eq("date", date), "id,service_type,unit_code,status,postpone_reason,notes"),
    q("pest_schedule_rows"),
    q("pest_schedule_done", (b) => b.eq("date", date)),
    q("client_violations", (b) => b.gte("created_at", dayBefore), "id,created_at,photo_count"),
    q("audit_log", (b) => b.eq("day", date).in("table_name", ["suppliers", "supplier_kpi", "supplier_invoices"]).order("at"), "at,user_name,table_name,row_label,action,changes"),
    q("verify_sessions", (b) => b.eq("date", date)),
    q("verify_checks", (b) => b.eq("date", date), "id,status,worker_count"),
    q("card_handover", undefined, "user_id,holder_name"),
  ]);

  const runIds = runs.map((r) => r.id);
  const runItems = runIds.length ? await q("task_run_items", (b) => b.in("run_id", runIds)) : [];

  const prof = new Map(profiles.map((p) => [p.id, p]));
  const zoneById = new Map(zones.map((z) => [z.id, z]));

  // moved-to-evening rows count as present in the evening (same rule as the app)
  const evRows = presence.filter((p) => (p.shift || "morning") === "evening");
  const effective = presence.slice();
  presence.forEach((p) => {
    if (p.moved_to_evening && (p.shift || "morning") === "morning" && p.present !== true &&
        !evRows.some((x) => x.user_id === p.user_id)) {
      effective.push({ ...p, shift: "evening", present: true, _moved: true });
    }
  });
  // anyone who attended the morning shift is never shown as absent in the evening
  const morningPresent = new Set(effective.filter((p) => (p.shift || "morning") === "morning" && p.present === true).map((p) => p.user_id));

  const nameOf = (uid: string) => {
    const p = effective.filter((x) => x.user_id === uid).sort((a, b) => (b.present === true ? 1 : 0) - (a.present === true ? 1 : 0))[0];
    return cleanName(p && p.actual_name) || cleanName((cardHolders.find((c) => c.user_id === uid) || {}).holder_name) || cleanName(prof.get(uid)?.full_name) || "بدون اسم";
  };
  const roleOf = (uid: string) => prof.get(uid)?.role ?? "";
  const roleLabel = (r: string) =>
    ({ hk_manager: "مدير الموقع", hk_admin: "إداري HK", hk_senior_supervisor: "مشرف أول", supervisor: "مشرف", fm_dispatcher: "FM Dispatcher" } as Record<string, string>)[r] || r;

  // ---------- distribution structure + presence + absence per shift ----------
  let structure = "", attendance = "";
  for (const sh of ["morning", "evening"]) {
    const shName = sh === "morning" ? "الوردية الصباحية" : "الوردية المسائية";
    const rows = effective.filter((p) => (p.shift || "morning") === sh);
    const present = rows.filter((p) => p.present === true);
    const notPresent = rows.filter((p) => p.present !== true);
    const attendedMorning = sh === "evening" ? notPresent.filter((p) => morningPresent.has(p.user_id)) : [];
    const absent = sh === "evening" ? notPresent.filter((p) => !morningPresent.has(p.user_id)) : notPresent;
    const seniors = present.filter((p) => roleOf(p.user_id) === "hk_senior_supervisor");
    const sups = present.filter((p) => roleOf(p.user_id) === "supervisor");

    structure += h3(shName);
    const lines: string[][] = [];
    if (sh === "morning") {
      const used = new Set<string>();
      seniors.forEach((s) => {
        const zs = zoneAssign.filter((z) => z.senior_id === s.user_id && z.shift === sh).map((z) => zoneById.get(z.zone_id)).filter(Boolean);
        const mem = sups.filter((v) => {
          const a = supAssign.find((x) => x.supervisor_id === v.user_id && x.shift === sh);
          return a && a.kind === "zone" && zs.some((z: any) => z.id === a.zone_id);
        });
        mem.forEach((v) => used.add(v.user_id));
        lines.push(["مشرف أول: " + esc(nameOf(s.user_id)), esc(zs.map((z: any) => z.name).join(" + ") || "بدون زون"), mem.map((v) => esc(nameOf(v.user_id))).join("، ") || "-"]);
      });
      const units = sups.filter((v) => { const a = supAssign.find((x) => x.supervisor_id === v.user_id && x.shift === sh); return a && a.kind === "units"; });
      units.forEach((v) => used.add(v.user_id));
      if (units.length) lines.push(["مشرفو وحدات", "-", units.map((v) => esc(nameOf(v.user_id))).join("، ")]);
      const rest = sups.filter((v) => !used.has(v.user_id));
      if (rest.length) lines.push(["لسه ما اتوزعوش", "-", rest.map((v) => esc(nameOf(v.user_id))).join("، ")]);
    } else {
      const units = sups.filter((v) => v.scope === "units");
      const general = sups.filter((v) => v.scope !== "units");
      lines.push(["المشرفون الأوائل", "من غير زونات", seniors.map((s) => esc(nameOf(s.user_id))).join("، ") || "-"]);
      lines.push(["مشرفو المسائية (كل المهام المجدولة)", "-", general.map((v) => esc(nameOf(v.user_id)) + (v._moved ? " (مرحّل من الصباحية)" : "")).join("، ") || "-"]);
      if (units.length) lines.push(["مشرفو وحدات", "-", units.map((v) => esc(nameOf(v.user_id))).join("، ")]);
    }
    structure += table(["الدور", "الزون", "الأسماء"], lines);

    attendance += h3(shName);
    attendance += `<div style="font-size:12px;margin-bottom:4px;">الحاضرون: <b>${present.length}</b> · الغائبون: <b>${absent.filter((p) => !p.moved_to_evening).length}</b>${sh === "morning" && absent.some((p) => p.moved_to_evening) ? ` · مرحّلون للمسائية: <b>${absent.filter((p) => p.moved_to_evening).length}</b>` : ""}${attendedMorning.length ? ` · حضروا في الصباحية: <b>${attendedMorning.length}</b>` : ""}</div>`;
    attendance += table(["الحالة", "الاسم", "الدور"],
      [
        ...present.map((p) => ["حاضر", esc(nameOf(p.user_id)) + (p._moved ? " (مرحّل من الصباحية)" : ""), esc(roleLabel(roleOf(p.user_id)))]),
        ...attendedMorning.map((p) => ["حضر في الصباحية", esc(nameOf(p.user_id)), esc(roleLabel(roleOf(p.user_id)))]),
        ...absent.map((p) => [p.moved_to_evening ? "مرحّل للمسائية" : "غائب", esc(nameOf(p.user_id)), esc(roleLabel(roleOf(p.user_id)))]),
      ]);
  }

  // ---------- zones (information only) ----------
  const listById = new Map(lists.map((l) => [l.id, l]));
  const zoneRows = zones.slice().sort((a, b) => (a.number || 0) - (b.number || 0)).map((z) => {
    const names = zoneTasks.filter((t) => t.zone_id === z.id).map((t) => (listById.get(t.list_id) as any)?.name).filter(Boolean);
    return [esc(z.name || ("زون " + z.number)), names.length ? names.map((n: string) => esc(n)).join("، ") : "لا توجد مناطق مضافة"];
  });
  const zonesInfo = h2("الزونات ومحتواها (للمعلومية)") + table(["الزون", "المناطق / القوائم داخله"], zoneRows);

  // ---------- scheduled tasks ----------
  let missedCount = 0;
  const taskRows = runs.map((r) => {
    const l: any = listById.get(r.list_id) || {};
    const its = items.filter((i) => i.list_id === r.list_id && i.active !== false);
    const done = runItems.filter((ri) => ri.run_id === r.id && ri.done === true).length;
    const closeMin = l.close_time ? (() => { const m = /^(\d{1,2}):(\d{2})/.exec(l.close_time); return m ? parseInt(m[1], 10) * 60 + parseInt(m[2], 10) : null; })() : null;
    const missed = r.status !== "completed" && !r.supervisor_marked_done && closeMin !== null && now.minutes >= closeMin;
    if (missed) missedCount++;
    const state = r.status === "completed" ? "تم اعتمادها" : (r.supervisor_marked_done ? "بانتظار اعتماد المشرف الأول" : (missed ? "⛔ أُغلقت قبل الإنجاز" : "قيد التنفيذ"));
    const sh = l.shift === "evening" ? "مسائي" : (l.shift === "morning" ? "صباحي" : "الاثنين");
    return [esc(l.name || "-"), sh, r.assigned_to ? esc(nameOf(r.assigned_to)) : "-", `${done}/${its.length}`, state,
      r.verified_by ? esc(nameOf(r.verified_by)) : "-", String(r.rework_count ?? 0)];
  });
  const tasksDone = runs.filter((r) => r.status === "completed").length;

  // ---------- services ----------
  const notesCount = (id: string) => unitNotes.filter((n) => n.delivery_unit_id === id).length;
  const delivRows = deliveries.sort((a, b) => String(a.client_arrival_time || "").localeCompare(String(b.client_arrival_time || "")))
    .map((d) => [esc(d.unit_code), fmt12(d.client_arrival_time), esc(d.special_instructions || "-"), esc(STATUS[d.status] || d.status),
      esc(d.postpone_reason || "-"), esc(d.notes || "-"), String(notesCount(d.id))]);
  const orderRows = orders.map((o) => [esc(o.unit_code || "-"), esc(ORDER_TYPE[o.order_type] || o.order_type), fmt12(o.scheduled_time),
    o.price != null ? esc(Number(o.price).toLocaleString("en-US")) + " ج.م" : "-", o.payment_status === "paid" ? "مدفوع" : "غير مدفوع",
    esc(STATUS[o.status] || o.status), esc(({ approved: "معتمد", pending: "بانتظار الاعتماد", rejected: "مرفوض" } as Record<string, string>)[o.approval_status] || (o.approval_status ? o.approval_status : "معتمد")),
    esc(o.postpone_reason || o.opm_notes || "-")]);
  const pestReqRows = pest.map((p) => [esc(p.unit_code || "-"), esc(PEST_TYPE[p.service_type] || p.service_type), fmt12(p.scheduled_time),
    p.price != null ? esc(Number(p.price).toLocaleString("en-US")) + " ج.م" : "-", p.payment_status === "paid" ? "مدفوع" : "غير مدفوع",
    esc(STATUS[p.status] || p.status), p.assigned_supervisor_id ? esc(nameOf(p.assigned_supervisor_id)) : "-"]);

  // side services: all of today's units (every type, every status)
  const sideRows = sideUnits.slice().sort((a, b) => String(a.service_type).localeCompare(String(b.service_type)))
    .map((x) => [esc(SS_TYPE[x.service_type] || x.service_type), esc(x.unit_code || "-"), esc(STATUS[x.status] || x.status), esc(x.postpone_reason || "-"), esc(x.notes || "-")]);

  // ---------- service lists (pest works) ----------
  const cairoDateOf = (iso: string) => new Intl.DateTimeFormat("en-CA", { timeZone: "Africa/Cairo" }).format(new Date(iso));
  const cairoTimeOf = (iso: string) => new Date(iso).toLocaleTimeString("ar-EG", { timeZone: "Africa/Cairo", hour: "numeric", minute: "2-digit", hour12: true });
  const svcSection = (service: string, title: string) => {
    const ls = svcLists.filter((l) => l.service === service).sort((a, b) => (a.position || 0) - (b.position || 0));
    if (!ls.length) return h2(title) + `<div style="font-size:12px;color:#777;margin:4px 0 10px;">لا توجد قوائم.</div>`;
    const sItems = svcItems.filter((i) => i.service === service || ls.some((l) => l.id === i.list_id));
    let totalAll = 0, doneAll = 0;
    const listRows = ls.map((l) => {
      const its = sItems.filter((i) => i.list_id === l.id);
      const done = its.filter((i) => i.done).length;
      totalAll += its.length; doneAll += done;
      const pct = its.length ? Math.round((done * 100) / its.length) : 0;
      const today = its.filter((i) => i.done && i.done_at && cairoDateOf(i.done_at) === date).length;
      let cycle = "قيد التنفيذ";
      if (service === "facade") {
        // E1 / E2 = مرحلة (180 يوم)، الأبراج = برج (60 يوم) — نفس منطق التطبيق (cycle_days)
        const isBld = /عمارات|(^|[^a-z0-9])e\s*-?\s*[12](?![0-9])/i.test(String(l.name || ""));
        const noun = isBld ? "المرحلة" : "البرج";
        const days = Number(l.cycle_days) || 60;
        if (l.completed_at) {
          const left = Math.max(0, Math.ceil((new Date(l.completed_at).getTime() + days * 86400000 - Date.now()) / 86400000));
          cycle = `تم الانتهاء من ${noun} — هيتصفّر بعد ${left} يوم`;
        } else if (its.length && done === its.length) cycle = "مكتمل (لم يُسجَّل الانتهاء)";
      }
      return [esc(l.name), `${done}/${its.length}`, `${pct}%`, String(today), esc(cycle)];
    });
    const overall = totalAll ? Math.round((doneAll * 100) / totalAll) : 0;
    const doneToday = sItems.filter((i) => i.done && i.done_at && cairoDateOf(i.done_at) === date)
      .sort((a, b) => String(a.done_at).localeCompare(String(b.done_at)))
      .map((i) => [esc((ls.find((l) => l.id === i.list_id) || {}).name || "-"), esc(i.label), esc(cairoTimeOf(i.done_at)),
        esc(cleanName(i.done_by_name) || "-"), i.done_shift === "evening" ? "مسائي" : (i.done_shift === "morning" ? "صباحي" : "-")]);
    const presRows = svcPresence.filter((p) => p.service === service)
      .sort((a, b) => String(a.created_at).localeCompare(String(b.created_at)));
    const isFac = service === "facade";
    const who = presRows.map((p) => [esc(cleanName(p.person_name) || "-"), p.shift === "evening" ? "مسائي" : "صباحي"]
      .concat(isFac ? [p.workers != null ? String(p.workers) : "-"] : []).concat([esc(cairoTimeOf(p.created_at))]));
    // total workers = latest check-in of every person per shift (a person who re-registers is not counted twice)
    const lastBy = new Map<string, any>(); presRows.forEach((p) => lastBy.set(p.user_id + "|" + p.shift, p));
    const workersTotal = [...lastBy.values()].reduce((sum, p) => sum + (Number(p.workers) || 0), 0);
    return h2(title) +
      `<div style="font-size:12px;margin:2px 0 4px;">نسبة الإنجاز الإجمالية: <b>${overall}%</b> (${doneAll}/${totalAll})</div>` +
      table(["القائمة", "المنجز", "النسبة", "منجز النهاردة", "الحالة"], listRows) +
      h3("البنود المنجزة النهاردة") + table(["القائمة", "البند", "الوقت", "المنفذ", "الشفت"], doneToday) +
      h3("الحاضرون من مشرفي الخدمة النهاردة") +
      (isFac ? `<div style="font-size:12px;margin:2px 0 4px;">إجمالي العمالة المسجّلة النهاردة: <b>${workersTotal}</b></div>` : "") +
      table(isFac ? ["الاسم", "الشفت", "العمالة", "وقت التسجيل"] : ["الاسم", "الشفت", "وقت التسجيل"], who);
  };

  // pest: everything done today from the daily scheduled work (pest_schedule_rows + pest_schedule_done)
  const wd = psWeekdayOf(date);
  const todayRows = pestRows.filter((r) => r.weekday === wd);
  const doneMap = new Map(pestDone.map((d) => [d.row_id, d]));
  const doneRows = todayRows.filter((r) => doneMap.has(r.id))
    .sort((a, b) => String(a.phase).localeCompare(String(b.phase)) || String(a.start_time).localeCompare(String(b.start_time)))
    .map((r) => { const d: any = doneMap.get(r.id); return [esc(r.phase), esc(SHIFT_AR[r.shift] || r.shift), `${fmt12(r.start_time)} - ${fmt12(r.end_time)}`, esc(r.task),
      esc(cleanName(d.done_by_name) || "-"), d.done_at ? esc(cairoTimeOf(d.done_at)) : "-"]; });
  const pestSched = h2("مكافحة الحشرات — الشغل المنفذ من الجدول اليومي") +
    `<div style="font-size:12px;margin:2px 0 4px;">منفذ النهاردة: <b>${doneRows.length}</b> من <b>${todayRows.length}</b> بند مجدول · لم يُنفذ: <b>${Math.max(0, todayRows.length - doneRows.length)}</b></div>` +
    table(["المرحلة", "الشيفت", "الميعاد", "المهمة", "المنفذ", "وقت التنفيذ"], doneRows);

  // ---------- client violations (numbers only) ----------
  const todayViol = violations.filter((v) => v.created_at && cairoDateOf(v.created_at) === date);
  const violPhotos = todayViol.reduce((s, v) => s + (Number(v.photo_count) || 0), 0);
  const violSection = h2("مخالفات العملاء") +
    `<div style="font-size:13px;margin:4px 0 10px;">عدد المخالفات النهاردة: <b>${todayViol.length}</b> · عدد الصور: <b>${violPhotos}</b></div>`;

  // ---------- supplier changes (only when something changed today) ----------
  const supVal = (k: string, v: unknown) => {
    if (v === null || v === undefined || v === "") return "—";
    const s = SUP_VAL[k] && SUP_VAL[k][String(v)] ? SUP_VAL[k][String(v)] : (typeof v === "object" ? JSON.stringify(v) : String(v));
    return s.length > 60 ? s.slice(0, 57) + "…" : s;
  };
  let supSection = "";
  if (supAudit.length) {
    const rows = supAudit.map((r) => {
      const ch = (r.changes || {}) as Record<string, any>;
      const det = Object.keys(ch).filter((k) => !SUP_HIDE.has(k)).slice(0, 6).map((k) => {
        const lab = SUP_FIELD[k] || k, c = ch[k] || {};
        return r.action === "update" ? `${esc(lab)}: ${esc(supVal(k, c.o))} ← <b>${esc(supVal(k, c.n))}</b>` : `${esc(lab)}: ${esc(supVal(k, r.action === "insert" ? c.n : c.o))}`;
      }).join("<br>");
      return [esc(cairoTimeOf(r.at)), esc(ACTION_AR[r.action] || r.action), esc(SUP_TABLE[r.table_name] || r.table_name), esc(r.row_label || "-"), det || "-", esc(cleanName(r.user_name) || "-")];
    });
    supSection = h2("تغييرات ملف الموردين النهاردة") + table(["الوقت", "العملية", "النوع", "البيان", "التفاصيل", "بواسطة"], rows);
  }

  // ---------- identity verification (only if a call happened today, numbers only) ----------
  let verSection = "";
  const vs: any = vSessions.find((s) => s.call_started_at);
  if (vs) {
    const c = (st: string[]) => vChecks.filter((x) => st.includes(x.status)).length;
    const scanned = vChecks.reduce((s, x) => s + (Number(x.worker_count) || 0), 0);
    verSection = h2("التحقق من الهوية — نداء النهاردة") +
      table(["بدأ النداء", "عمال مسجّلون", "مشرفون مسجّلون", "مشرفون مطلوبون", "مطابق", "غير مطابق", "لم يرد", "جاري", "عمال اتمسحوا"],
        [[esc(cairoTimeOf(vs.call_started_at)), String(vs.workers_count ?? 0), String(vs.supervisors_count ?? 0), String(vChecks.length),
          String(c(["matched"])), String(c(["mismatch"])), String(c(["no_response"])), String(c(["pending", "acknowledged", "selfie_ok", "submitted"])), String(scanned)]]);
  }

  const title = `تقرير Silversands — ${date} — ${slotLabel}`;
  const html = `<div dir="rtl" style="font-family:Tahoma,Arial,sans-serif;color:#111;max-width:900px;margin:auto;padding:10px;">
    <h1 style="margin:0 0 4px;font-size:20px;">${esc(title)}</h1>
    <div style="font-size:12px;color:#555;margin-bottom:6px;">وقت التوليد (القاهرة): ${esc(hm)}</div>
    ${h2("الهيكل التوزيعي اليومي")}${structure}
    ${zonesInfo}
    ${h2("الحضور والغياب في كل وردية")}${attendance}
    ${h2("المهام المجدولة")}<div style="font-size:12px;margin-bottom:4px;">الإجمالي: <b>${runs.length}</b> · معتمدة: <b>${tasksDone}</b> · أُغلقت قبل الإنجاز: <b style="color:#b3261e;">${missedCount}</b></div>
    ${table(["القائمة", "الوردية", "مسندة إلى", "البنود المنفذة", "الحالة", "اعتمدها", "إعادة تنفيذ"], taskRows)}
    ${h2("وحدات التسليمات")}${summary(deliveries)}
    ${table(["كود الوحدة", "ميعاد وصول العميل", "تعليمات خاصة", "الحالة", "سبب التأجيل", "ملاحظات", "بلاغات المشرف"], delivRows)}
    ${h2("الخدمة المدفوعة")}${summary(orders)}
    ${table(["الوحدة", "النوع", "الميعاد", "السعر", "الدفع", "الحالة", "الاعتماد", "ملاحظات"], orderRows)}
    ${h2("الخدمات الجانبية")}${summary(sideUnits)}
    ${table(["النوع", "الوحدة", "الحالة", "سبب التأجيل", "ملاحظات"], sideRows)}
    ${pestSched}
    ${svcSection("pest", "أعمال مكافحة الحشرات (القوائم)")}
    ${h2("طلبات مكافحة الحشرات (الوحدات)")}${summary(pest)}
    ${table(["الوحدة", "النوع", "الميعاد", "السعر", "الدفع", "الحالة", "المشرف"], pestReqRows)}
    ${svcSection("facade", "أعمال نظافة الواجهات (المهام المنجزة وآخر تحديث)")}
    ${svcSection("waste", "أعمال رفع المخلفات (المهام المنجزة وآخر تحديث)")}
    ${violSection}
    ${supSection}
    ${verSection}
  </div>`;
  return { title, html };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    const sb = createClient(SUPABASE_URL, SERVICE_KEY);
    const token = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
    const { data: u } = await sb.auth.getUser(token);
    if (!u?.user) return json({ error: "unauthorized" }, 401);
    const { data: prof } = await sb.from("profiles").select("role").eq("id", u.user.id).maybeSingle();
    if (!prof || !["admin", "opm"].includes(prof.role)) return json({ error: "forbidden" }, 403);

    const now = cairoNow();
    const slot = "manual_" + now.hm.replace(":", "");
    const { title, html } = await buildReport(sb, now.date, "الساعة " + fmt12(now.hm), now.hm);

    const { error: insErr } = await sb.from("daily_reports").upsert(
      { report_date: now.date, slot, subject: title, html, email_status: "not_sent" },
      { onConflict: "report_date,slot" },
    );
    if (insErr) return json({ error: "save failed: " + insErr.message }, 500);

    // keep 30 days only
    const cutoff = new Date(Date.now() - 30 * 86400000).toISOString().slice(0, 10);
    await sb.from("daily_reports").delete().lt("report_date", cutoff);

    return json({ ok: true, slot, subject: title, html });
  } catch (e) {
    return json({ error: String((e as Error).message || e) }, 500);
  }
});