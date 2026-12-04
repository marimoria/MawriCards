-- 09_hak_akses.sql  —  hak akses peran API (proyek ini tidak memberi hak tabel/fungsi ke anon & authenticated secara otomatis)
-- Tanpa GRANT, kebijakan RLS di 05 tidak pernah dipakai. Semua tabel ber-RLS dan semua view (kecuali v_katalog_publik)
-- security_invoker, jadi baris tetap dibatasi kebijakan.
BEGIN;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO authenticated;
GRANT ALL ON ALL TABLES IN SCHEMA public TO service_role;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO authenticated, service_role;
-- situs katalog publik (anon) hanya membaca tabel katalog dan v_katalog_publik
GRANT SELECT ON rarity, seri, karakter, produk, produk_karakter, promo, promo_item, event_referral, v_katalog_publik TO anon;

-- fungsi trigger dan fungsi internal tidak dipanggil langsung dari situs
DO $$ DECLARE f regprocedure;
BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
           WHERE n.nspname = 'public' AND p.proname LIKE 'trg\_%' LOOP
    EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
  END LOOP;
END $$;
REVOKE EXECUTE ON FUNCTION fn_peran_aktif, fn_staf_aktif FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION fn_peran_aktif, fn_staf_aktif TO authenticated, service_role;   -- dipakai kebijakan RLS
REVOKE EXECUTE ON FUNCTION fn_batalkan_lewat_batas_dp FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION fn_batalkan_lewat_batas_dp TO service_role;
REVOKE EXECUTE ON FUNCTION fn_konfirmasi_pesanan FROM PUBLIC, anon;
COMMIT;
