-- 10_bucket_cron.sql  —  bucket bukti transfer, jadwal pembatalan otomatis DP, perbaikan advisor
-- Diterapkan di MawriaCards 4 Des 2026 (migrasi revisi_12_bucket_cron).
BEGIN;
-- Perbaikan advisor: search_path tetap untuk fungsi bantu status
ALTER FUNCTION fn_urutan_status(text) SET search_path = public;

-- Bucket privat untuk bukti transfer (BR-29..31)
INSERT INTO storage.buckets (id, name, public) VALUES ('bukti-bayar', 'bukti-bayar', false)
ON CONFLICT (id) DO NOTHING;
-- Siapa saja boleh MENGUNGGAH bukti (form tanpa login), tapi tidak bisa melihat file orang lain
CREATE POLICY unggah_bukti ON storage.objects FOR INSERT TO anon, authenticated
  WITH CHECK (bucket_id = 'bukti-bayar');
-- Hanya staf aktif yang bisa melihat bukti
CREATE POLICY staf_lihat_bukti ON storage.objects FOR SELECT TO authenticated
  USING (bucket_id = 'bukti-bayar' AND (SELECT fn_staf_aktif()) IS NOT NULL);

-- BR-28: batalkan pesanan lewat batas bayar DP, tiap jam menit ke-5 (hanya bekerja bila parameter AUTO_BATAL = 1)
CREATE EXTENSION IF NOT EXISTS pg_cron;
SELECT cron.schedule('batal-lewat-dp', '5 * * * *', $$SELECT public.fn_batalkan_lewat_batas_dp()$$);
COMMIT;
