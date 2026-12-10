-- Silversands — رقم الفاتورة في فواتير الموردين (شغّله مرة واحدة على المشروع الشغّال)
alter table public.supplier_invoices add column if not exists invoice_no text;
