-- 05_rls.sql  —  Row Level Security (BR-54..59)
BEGIN;
DO $$ DECLARE t TEXT;
BEGIN
  FOR t IN SELECT tablename FROM pg_tables WHERE schemaname = 'public' LOOP
    EXECUTE format('ALTER TABLE %I ENABLE ROW LEVEL SECURITY', t);
  END LOOP;
END $$;

-- 1) Katalog publik: dibaca siapa saja (situs katalog)
CREATE POLICY katalog_rarity ON rarity          FOR SELECT TO anon, authenticated USING (true);
CREATE POLICY katalog_seri ON seri            FOR SELECT TO anon, authenticated USING (true);
CREATE POLICY katalog_karakter ON karakter        FOR SELECT TO anon, authenticated USING (true);
CREATE POLICY katalog_produk ON produk          FOR SELECT TO anon, authenticated USING (true);
CREATE POLICY katalog_produk_karakter ON produk_karakter FOR SELECT TO anon, authenticated USING (true);
CREATE POLICY katalog_promo ON promo           FOR SELECT TO anon, authenticated USING (true);
CREATE POLICY katalog_promo_item ON promo_item      FOR SELECT TO anon, authenticated USING (aktif);
CREATE POLICY katalog_event_referral ON event_referral  FOR SELECT TO anon, authenticated USING (true);
-- penawaran (harga RMB, toko, modal) TIDAK dibuka ke publik: situs membaca v_katalog_publik

-- 2) Staf: akses menurut peran
CREATE POLICY staf_kelola_owner ON staf FOR ALL TO authenticated USING ((SELECT fn_peran_aktif()) = 'OWNER') WITH CHECK ((SELECT fn_peran_aktif()) = 'OWNER');
CREATE POLICY staf_lihat_diri ON staf FOR SELECT TO authenticated USING (auth_user_id = (SELECT auth.uid()));

DO $$ DECLARE t TEXT; r TEXT;
BEGIN
  -- tabel => peran yang boleh mengelola (Owner selalu boleh)
  FOR t, r IN VALUES
    ('rarity','PROCUREMENT'), ('seri','PROCUREMENT'), ('karakter','PROCUREMENT'), ('produk','PROCUREMENT'),
    ('produk_karakter','PROCUREMENT'), ('toko','PROCUREMENT'), ('penawaran','PROCUREMENT'),
    ('checkout_toko','PROCUREMENT'), ('batch','PROCUREMENT'),
    ('client','CS'), ('akun_shopee','CS'), ('kode_referral','CS'), ('voucher_referral','CS'),
    ('pesanan','CS'), ('pembayaran','CS'), ('refund','CS'),
    ('pengiriman','PD'), ('pembelian_kemasan','PD')
  LOOP
    EXECUTE format('CREATE POLICY %s_kelola ON %I FOR ALL TO authenticated USING ((SELECT fn_peran_aktif()) IN (''OWNER'',%L)) WITH CHECK ((SELECT fn_peran_aktif()) IN (''OWNER'',%L))', t, t, r, r);
  END LOOP;
  -- tabel yang hanya Owner kelola
  FOR t IN VALUES ('shipper'),('tarif_shipper'),('parameter'),('tingkat_fee_custom'),('harga_pasar'),
                  ('event_referral'),('promo'),('promo_item'),('biaya_operasional'),('log_audit') LOOP
    EXECUTE format('CREATE POLICY %s_kelola_owner ON %I FOR ALL TO authenticated USING ((SELECT fn_peran_aktif()) = ''OWNER'') WITH CHECK ((SELECT fn_peran_aktif()) = ''OWNER'')', t, t);
  END LOOP;
  -- semua staf aktif boleh membaca data operasional
  FOR t IN VALUES ('toko'),('shipper'),('tarif_shipper'),('parameter'),('tingkat_fee_custom'),('client'),('akun_shopee'),
                  ('pesanan'),('baris_pesanan'),('checkout_toko'),('batch'),('pengiriman'),('pembelian_kemasan'),
                  ('riwayat_baris'),('kode_referral'),('voucher_referral'),('harga_pasar') LOOP
    EXECUTE format('CREATE POLICY %s_baca_staf ON %I FOR SELECT TO authenticated USING ((SELECT fn_peran_aktif()) IS NOT NULL)', t, t);
  END LOOP;
END $$;

-- baris_pesanan: CS mengubah status awal, Procurement status pengadaan/kondisi, PD lewat pengiriman
CREATE POLICY baris_pesanan_ubah ON baris_pesanan FOR UPDATE TO authenticated
  USING ((SELECT fn_peran_aktif()) IN ('OWNER','CS','PROCUREMENT')) WITH CHECK ((SELECT fn_peran_aktif()) IN ('OWNER','CS','PROCUREMENT'));
CREATE POLICY baris_pesanan_tambah ON baris_pesanan FOR INSERT TO authenticated WITH CHECK ((SELECT fn_peran_aktif()) IN ('OWNER','CS'));
-- pembayaran: Procurement dan PD tidak melihat data pembayaran (BR-54)
CREATE POLICY pembayaran_baca_staf ON pembayaran FOR SELECT TO authenticated USING ((SELECT fn_peran_aktif()) IN ('OWNER','CS'));

-- 3) Client yang login hanya melihat datanya sendiri (BR-59)
CREATE POLICY client_lihat_diri ON client FOR SELECT TO authenticated USING (auth_user_id = (SELECT auth.uid()));
CREATE POLICY pesanan_milik_client ON pesanan FOR SELECT TO authenticated
  USING (id_client IN (SELECT id_client FROM client WHERE auth_user_id = (SELECT auth.uid())));
CREATE POLICY baris_pesanan_milik_client ON baris_pesanan FOR SELECT TO authenticated
  USING (id_pesanan IN (SELECT p.id_pesanan FROM pesanan p JOIN client c ON c.id_client = p.id_client WHERE c.auth_user_id = (SELECT auth.uid())));
CREATE POLICY pembayaran_milik_client ON pembayaran FOR SELECT TO authenticated
  USING (id_pesanan IN (SELECT p.id_pesanan FROM pesanan p JOIN client c ON c.id_client = p.id_client WHERE c.auth_user_id = (SELECT auth.uid())));
CREATE POLICY pembayaran_kirim_client ON pembayaran FOR INSERT TO authenticated
  WITH CHECK (status_verifikasi = 'MENUNGGU' AND
              id_pesanan IN (SELECT p.id_pesanan FROM pesanan p JOIN client c ON c.id_client = p.id_client WHERE c.auth_user_id = (SELECT auth.uid())));
CREATE POLICY pengiriman_milik_client ON pengiriman FOR SELECT TO authenticated
  USING (id_client IN (SELECT id_client FROM client WHERE auth_user_id = (SELECT auth.uid())));

-- 4) Fungsi yang boleh dipanggil dari situs
REVOKE EXECUTE ON FUNCTION fn_buat_pesanan, fn_konfirmasi_pesanan, fn_batalkan_lewat_batas_dp, fn_cek_pesanan FROM PUBLIC;
GRANT EXECUTE ON FUNCTION fn_buat_pesanan, fn_cek_pesanan TO anon, authenticated;
GRANT EXECUTE ON FUNCTION fn_konfirmasi_pesanan TO authenticated;
GRANT SELECT ON v_katalog_publik TO anon, authenticated;
COMMIT;
