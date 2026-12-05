-- 12_situs_web.sql  —  RPC tambahan untuk situs web CRUD (folder web/)
-- Diterapkan di MawriaCards 4 Des 2026 (migrasi revisi_13_situs_web, revisi_14_katalog_json, revisi_15_trigger_definer).
BEGIN;

-- TR-09: client mengirim bukti pembayaran dari situs tanpa login (pengganti Google Form pembayaran).
-- Identitas dicek dengan kode pesanan + 4 digit terakhir WhatsApp; file bukti sudah diunggah ke bucket bukti-bayar.
CREATE OR REPLACE FUNCTION fn_kirim_pembayaran(
    p_kode TEXT, p_wa4 TEXT, p_jenis TEXT, p_nominal NUMERIC, p_metode TEXT, p_nama TEXT, p_bukti TEXT)
RETURNS TEXT LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_pesanan INT; v_kode TEXT;
BEGIN
    SELECT p.id_pesanan INTO v_pesanan
      FROM pesanan p JOIN client c ON c.id_client = p.id_client
     WHERE p.kode_pesanan = upper(trim(p_kode)) AND right(c.no_whatsapp, 4) = trim(p_wa4);
    IF v_pesanan IS NULL THEN RAISE EXCEPTION 'Kode pesanan atau 4 digit WhatsApp tidak cocok'; END IF;
    IF upper(p_jenis) NOT IN ('DP','PELUNASAN','DENDA') THEN RAISE EXCEPTION 'Jenis pembayaran tidak dikenal'; END IF;
    IF NULLIF(trim(p_bukti),'') IS NULL OR p_bukti !~ ('^' || upper(trim(p_kode)) || '/') THEN
        RAISE EXCEPTION 'BR-29: bukti transfer wajib diunggah';
    END IF;
    INSERT INTO pembayaran (id_pesanan, jenis, nominal, metode, nama_pengirim, url_bukti)
    VALUES (v_pesanan, upper(p_jenis), p_nominal, upper(p_metode), trim(p_nama), p_bukti)
    RETURNING kode_pembayaran INTO v_kode;              -- BR-27 (pesanan harus sudah dikonfirmasi) dicek trigger
    RETURN v_kode;
END $$;

-- Promo yang sedang berjalan untuk katalog publik (tanpa membuka tabel penawaran ke anon)
CREATE OR REPLACE FUNCTION fn_promo_publik()
RETURNS TABLE (kode_produk VARCHAR, nama_promo VARCHAR, harga_promo NUMERIC, sisa BIGINT, boleh_dp BOOLEAN, selesai TIMESTAMPTZ)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
    SELECT ps.kode_produk, ps.nama_promo, ps.harga_promo, ps.sisa::bigint, ps.boleh_dp, p.selesai
      FROM v_promo_sisa ps JOIN promo p ON p.id_promo = ps.id_promo
     WHERE ps.aktif AND ps.berjalan AND ps.sisa > 0
$$;

-- Menautkan akun login (Supabase Auth) ke baris staf dengan email yang sama. Dipanggil situs setelah login.
CREATE OR REPLACE FUNCTION fn_tautkan_staf() RETURNS TEXT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_email TEXT := lower(auth.jwt() ->> 'email');
BEGIN
    IF auth.uid() IS NULL THEN RETURN NULL; END IF;
    UPDATE staf SET auth_user_id = auth.uid()
     WHERE lower(email) = v_email AND auth_user_id IS NULL AND aktif
       AND COALESCE((auth.jwt() ->> 'email_verified')::boolean, (auth.jwt() -> 'user_metadata' ->> 'email_verified')::boolean, true);
    RETURN fn_peran_aktif();
END $$;

-- Penyiapan pertama: bila belum ada staf sama sekali, akun yang login pertama menjadi OWNER (BR-54).
CREATE OR REPLACE FUNCTION fn_klaim_owner(p_nama TEXT) RETURNS TEXT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
    IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Harus login'; END IF;
    PERFORM pg_advisory_xact_lock(hashtext('klaim_owner'));
    IF EXISTS (SELECT 1 FROM staf) THEN RAISE EXCEPTION 'Owner sudah ada. Minta Owner menambahkan email Anda di menu Staf'; END IF;
    INSERT INTO staf (auth_user_id, nama_staf, email, peran)
    VALUES (auth.uid(), trim(p_nama), lower(auth.jwt() ->> 'email'), 'OWNER');
    RETURN 'OWNER';
END $$;

REVOKE EXECUTE ON FUNCTION fn_kirim_pembayaran, fn_promo_publik, fn_tautkan_staf, fn_klaim_owner FROM PUBLIC;
GRANT EXECUTE ON FUNCTION fn_kirim_pembayaran, fn_promo_publik TO anon, authenticated;
GRANT EXECUTE ON FUNCTION fn_tautkan_staf, fn_klaim_owner TO authenticated;

COMMIT;

-- Katalog publik dalam satu panggilan (jsonb) agar tidak terpotong batas 1.000 baris PostgREST
-- (migrasi revisi_14_katalog_json)
BEGIN;
CREATE OR REPLACE FUNCTION fn_katalog_publik_json() RETURNS JSONB
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
    SELECT COALESCE(jsonb_agg(to_jsonb(k)), '[]'::jsonb) FROM fn_katalog_publik() k
$$;
REVOKE EXECUTE ON FUNCTION fn_katalog_publik_json FROM PUBLIC;
GRANT EXECUTE ON FUNCTION fn_katalog_publik_json TO anon, authenticated;
COMMIT;

-- Trigger kaskade berjalan sebagai pemilik: aksi awal sudah diizinkan RLS pada tabel induk,
-- tetapi riwayat_baris (hanya kebijakan SELECT) dan baris turunan tidak boleh menolak perubahan otomatis.
-- Tanpa ini, staf yang mengubah status baris lewat situs gagal dengan "row-level security policy for table riwayat_baris".
-- (migrasi revisi_15_trigger_definer)
BEGIN;
ALTER FUNCTION trg_baris_br38() SECURITY DEFINER;
ALTER FUNCTION trg_baris_br41() SECURITY DEFINER;
ALTER FUNCTION trg_pembayaran_br32() SECURITY DEFINER;
ALTER FUNCTION trg_batch_br39() SECURITY DEFINER;
ALTER FUNCTION trg_pengiriman_br44() SECURITY DEFINER;
ALTER FUNCTION trg_refund_br36_status() SECURITY DEFINER;
ALTER FUNCTION trg_pesanan_br48() SECURITY DEFINER;
ALTER FUNCTION trg_pesanan_br49() SECURITY DEFINER;
COMMIT;

-- Katalog publik dari materialized view (migrasi revisi_16_katalog_cache).
-- fn_harga_saran dihitung per listing sehingga katalog lengkap butuh ~4 detik, melewati statement_timeout anon (3 detik).
-- Materialized view disegarkan pg_cron tiap 10 menit, atau segera lewat tombol "Segarkan katalog" (fn_segarkan_katalog).
BEGIN;
CREATE MATERIALIZED VIEW mv_katalog_publik AS SELECT * FROM fn_katalog_publik();
CREATE UNIQUE INDEX idx_mv_katalog_publik_kode ON mv_katalog_publik (kode_produk);
REVOKE ALL ON mv_katalog_publik FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION fn_katalog_publik_json() RETURNS JSONB
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
    SELECT COALESCE(jsonb_agg(to_jsonb(k) ORDER BY k.nama_produk), '[]'::jsonb) FROM mv_katalog_publik k
$$;

CREATE OR REPLACE FUNCTION fn_segarkan_katalog() RETURNS INT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public SET statement_timeout = '60s' AS $$
DECLARE n INT;
BEGIN
    IF auth.uid() IS NOT NULL AND COALESCE(fn_peran_aktif(),'') NOT IN ('OWNER','PROCUREMENT') THEN
        RAISE EXCEPTION 'Hanya Owner atau Procurement yang dapat menyegarkan katalog';
    END IF;
    REFRESH MATERIALIZED VIEW CONCURRENTLY mv_katalog_publik;
    SELECT count(*) INTO n FROM mv_katalog_publik;
    RETURN n;
END $$;
REVOKE EXECUTE ON FUNCTION fn_segarkan_katalog FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION fn_segarkan_katalog TO authenticated;

SELECT cron.schedule('segarkan-katalog', '*/10 * * * *', $$REFRESH MATERIALIZED VIEW CONCURRENTLY public.mv_katalog_publik$$);
COMMIT;

-- =====================================================================
-- revisi_17_v_pesanan_lengkap: tampilan staf seperti tab Pesanan & Item Pesanan di Google Sheets
-- =====================================================================
-- Satu baris per pesanan seperti tab "Pesanan" di dashboard Google Sheets (dipakai halaman staf)
CREATE OR REPLACE VIEW v_pesanan_lengkap WITH (security_invoker = true) AS
SELECT p.id_pesanan, p.kode_pesanan, p.waktu_pesan, c.username_tiktok, c.nama_penerima, c.no_whatsapp, c.email,
       p.username_shopee, kr.kode AS kode_referral, pk.username_tiktok AS pemilik_kode, (p.id_voucher IS NOT NULL) AS pakai_voucher,
       t.jumlah_kartu, t.subtotal, p.diskon_referral, t.denda, t.total_tagihan, t.dp_minimum, t.dibayar, t.sisa_tagihan,
       t.status_bayar, t.progres_pesanan, t.laba_estimasi, p.sumber, p.catatan,
       p.dikonfirmasi_pada, p.batas_bayar_dp, p.tiba_gudang_pada, t.batas_pelunasan,
       p.id_pengiriman, pg.resi, pg.kurir, pg.link_shopee, pg.status AS status_pengiriman, p.id_client
FROM pesanan p
JOIN client c ON c.id_client = p.id_client
JOIN v_pesanan_tagihan t ON t.id_pesanan = p.id_pesanan
LEFT JOIN kode_referral kr ON kr.id_kode = p.id_kode_referral
LEFT JOIN client pk ON pk.id_client = kr.id_client
LEFT JOIN pengiriman pg ON pg.id_pengiriman = p.id_pengiriman;
GRANT SELECT ON v_pesanan_lengkap TO authenticated;

-- Satu baris per kartu seperti tab "Item Pesanan"
CREATE OR REPLACE VIEW v_item_pesanan WITH (security_invoker = true) AS
SELECT b.id_pesanan, b.no_baris, p.kode_pesanan, c.username_tiktok,
       COALESCE(pw.kode_produk, 'CUSTOM') AS kode_produk, COALESCE(pr.nama_produk, 'Custom CO') AS nama_produk,
       COALESCE(sh.nama_shipper, 'CiG Logistics') AS distributor, t.nama_toko, b.qty, b.harga_satuan,
       b.qty * b.harga_satuan AS subtotal, b.modal_satuan, b.qty * b.modal_satuan AS modal_total,
       b.qty * (b.harga_satuan - b.modal_satuan) AS profit, ck.no_order_shipper, bt.kode_batch,
       b.status, b.kondisi, b.diperbarui_pada, b.catatan, b.tautan_custom, b.harga_rmb_custom, b.wajib_lunas,
       COALESCE(pw.tautan, b.tautan_custom) AS link_produk, pm.nama_promo
FROM baris_pesanan b
JOIN pesanan p ON p.id_pesanan = b.id_pesanan
JOIN client c ON c.id_client = p.id_client
LEFT JOIN penawaran pw ON pw.id_penawaran = b.id_penawaran
LEFT JOIN produk pr ON pr.id_produk = pw.id_produk
LEFT JOIN shipper sh ON sh.id_shipper = pw.id_shipper
LEFT JOIN toko t ON t.id_toko = pw.id_toko
LEFT JOIN checkout_toko ck ON ck.id_checkout = b.id_checkout
LEFT JOIN batch bt ON bt.id_batch = b.id_batch
LEFT JOIN promo pm ON pm.id_promo = b.id_promo;
GRANT SELECT ON v_item_pesanan TO authenticated;

-- =====================================================================
-- revisi_18_beranda: blok tab "Beranda" Google Sheets untuk dashboard situs
-- =====================================================================
-- Kartu ringkasan tambahan (kolom baru di akhir v_dashboard)
CREATE OR REPLACE VIEW v_dashboard WITH (security_invoker = true) AS
SELECT count(*) AS total_pesanan,
       count(*) FILTER (WHERE progres_pesanan <> ALL (ARRAY['SELESAI', 'DIBATALKAN'])) AS pesanan_berjalan,
       COALESCE(sum(total_tagihan) FILTER (WHERE progres_pesanan <> 'DIBATALKAN'), 0) AS omzet,
       COALESCE(sum(dibayar), 0) AS dana_masuk,
       COALESCE(sum(sisa_tagihan) FILTER (WHERE progres_pesanan <> 'DIBATALKAN'), 0) AS sisa_tagihan,
       COALESCE(sum(laba_estimasi) FILTER (WHERE progres_pesanan <> 'DIBATALKAN'), 0) AS profit_estimasi,
       (SELECT count(*) FROM pembayaran WHERE status_verifikasi = 'MENUNGGU') AS pembayaran_belum_dicek,
       (SELECT COALESCE(sum(qty), 0) FROM baris_pesanan WHERE status = 'SIAP_CHECKOUT') AS kartu_siap_checkout,
       count(*) FILTER (WHERE status_bayar IN ('BELUM_BAYAR', 'DP_KURANG') AND progres_pesanan NOT IN ('MENUNGGU_KONFIRMASI', 'DIBATALKAN')) AS belum_bayar_dp_kurang,
       count(*) FILTER (WHERE status_bayar = 'LUNAS' AND progres_pesanan = 'TIBA_DI_GUDANG_ID') AS pesanan_siap_kirim,
       (SELECT count(*) FROM penawaran WHERE status = 'TERSEDIA') AS produk_di_katalog,
       (SELECT count(*) FROM v_kode_referral_status WHERE status_kode = 'AKTIF') AS kode_referral_aktif
FROM v_pesanan_tagihan;

-- Progres kartu per status, urut sesuai alur
CREATE OR REPLACE VIEW v_progres_kartu WITH (security_invoker = true) AS
SELECT s.status, s.urutan, COALESCE(sum(b.qty), 0) AS kartu
FROM unnest(ARRAY['MENUNGGU_KONFIRMASI', 'MENUNGGU_PEMBAYARAN', 'SIAP_CHECKOUT', 'SUDAH_CHECKOUT', 'DI_GUDANG_CHINA',
                  'DALAM_PENERBANGAN', 'TIBA_DI_BATAM', 'BATAM_KE_GUDANG_ID', 'TIBA_DI_GUDANG_ID', 'DIKEMAS', 'DIKIRIM', 'SELESAI'])
     WITH ORDINALITY AS s(status, urutan)
LEFT JOIN baris_pesanan b ON b.status = s.status
GROUP BY s.status, s.urutan;

-- Ringkasan per distributor (kartu yang tidak batal/refund)
CREATE OR REPLACE VIEW v_ringkas_distributor WITH (security_invoker = true) AS
SELECT sh.nama_shipper AS distributor, COALESCE(sum(i.qty), 0) AS kartu, COALESCE(sum(i.subtotal), 0) AS omzet,
       COALESCE(sum(i.modal_total), 0) AS modal, COALESCE(sum(i.profit), 0) AS profit,
       CASE WHEN COALESCE(sum(i.subtotal), 0) = 0 THEN 0 ELSE round(100 * sum(i.profit) / sum(i.subtotal), 1) END AS margin_persen
FROM shipper sh
LEFT JOIN v_item_pesanan i ON i.distributor = sh.nama_shipper AND i.status NOT IN ('DIBATALKAN', 'DIREFUND')
GROUP BY sh.id_shipper, sh.nama_shipper;

-- Kurs & tarif yang sedang berlaku
CREATE OR REPLACE VIEW v_kurs_tarif_aktif WITH (security_invoker = true) AS
SELECT * FROM (VALUES
  (1, 'Kurs CNY ke IDR (live)', fn_param('KURS_CNY_LIVE'), false),
  (2, 'Kurs dipakai untuk CiG', fn_kurs_shipper((SELECT id_shipper FROM shipper WHERE nama_shipper = 'CiG Logistics'), now()), false),
  (3, 'CiG udara (Rp/kg)', fn_tarif((SELECT id_shipper FROM shipper WHERE nama_shipper = 'CiG Logistics'), 'UDARA_PER_KG', now()), true),
  (4, 'J&T Batam ke rumah (Rp/kg)', fn_tarif((SELECT id_shipper FROM shipper WHERE nama_shipper = 'CiG Logistics'), 'LASTMILE_PER_KG', now()), true),
  (5, 'Kurs custom CO', fn_param('KURS_CUSTOM'), false),
  (6, 'Kurs Celine', fn_kurs_shipper((SELECT id_shipper FROM shipper WHERE nama_shipper = 'Celine'), now()), false)
) AS t(urutan, nama, nilai, rupiah);

-- Kode referral yang sudah dipakai, dengan status voucher pemiliknya
CREATE OR REPLACE VIEW v_referral_terpakai WITH (security_invoker = true) AS
SELECT s.kode, s.pemilik, s.dipakai_oleh, s.dipakai_di, s.status_kode, v.status AS status_voucher, v.berlaku_sampai
FROM v_kode_referral_status s
LEFT JOIN LATERAL (SELECT vr.status, vr.berlaku_sampai FROM voucher_referral vr WHERE vr.id_kode = s.id_kode
                   ORDER BY vr.id_voucher DESC LIMIT 1) v ON true
WHERE s.dipakai_di IS NOT NULL;

-- 6 bulan terakhir (WIB), termasuk bulan tanpa pesanan
CREATE OR REPLACE VIEW v_ringkas_6_bulan WITH (security_invoker = true) AS
WITH bln AS (
  SELECT generate_series(date_trunc('month', now() AT TIME ZONE 'Asia/Jakarta') - interval '5 months',
                         date_trunc('month', now() AT TIME ZONE 'Asia/Jakarta'), interval '1 month')::date AS bulan
), ps AS (
  SELECT date_trunc('month', waktu_pesan AT TIME ZONE 'Asia/Jakarta')::date AS bulan, count(*) AS pesanan,
         sum(total_tagihan) AS omzet, sum(laba_estimasi) AS profit_estimasi
  FROM v_pesanan_tagihan WHERE progres_pesanan <> 'DIBATALKAN' GROUP BY 1
), dm AS (
  SELECT date_trunc('month', waktu_kirim AT TIME ZONE 'Asia/Jakarta')::date AS bulan, sum(nominal) AS dana_masuk
  FROM pembayaran WHERE status_verifikasi = 'TERVERIFIKASI' GROUP BY 1
)
SELECT b.bulan, COALESCE(ps.pesanan, 0) AS pesanan, COALESCE(ps.omzet, 0) AS omzet,
       COALESCE(ps.profit_estimasi, 0) AS profit_estimasi, COALESCE(dm.dana_masuk, 0) AS dana_masuk
FROM bln b LEFT JOIN ps USING (bulan) LEFT JOIN dm USING (bulan);

GRANT SELECT ON v_dashboard, v_progres_kartu, v_ringkas_distributor, v_kurs_tarif_aktif, v_referral_terpakai, v_ringkas_6_bulan TO authenticated;

-- =====================================================================
-- revisi_19_kode_referral_situs: kode acak + daftar kode seperti tab "Kode Referral"
-- =====================================================================
-- Kode acak: konsonan + angka 2-9 (tanpa vokal, tanpa O/0/I/1), minimal 1 huruf dan 1 angka, belum dipakai
CREATE OR REPLACE FUNCTION fn_kode_referral_acak(p_panjang int DEFAULT 6)
RETURNS varchar LANGUAGE plpgsql VOLATILE SET search_path = public AS $$
DECLARE
  huruf constant text := 'BCDFGHJKMNPQRSTVWXYZ23456789';
  n int := LEAST(GREATEST(COALESCE(p_panjang, 6), 5), 10);
  k text;
BEGIN
  LOOP
    SELECT string_agg(substr(huruf, 1 + floor(random() * length(huruf))::int, 1), '') INTO k FROM generate_series(1, n);
    EXIT WHEN k ~ '[A-Z]' AND k ~ '[0-9]' AND NOT EXISTS (SELECT 1 FROM kode_referral WHERE kode = k);
  END LOOP;
  RETURN k;
END $$;
REVOKE EXECUTE ON FUNCTION fn_kode_referral_acak(int) FROM public, anon;
GRANT EXECUTE ON FUNCTION fn_kode_referral_acak(int) TO authenticated;

-- Satu baris per kode seperti tab "Kode Referral"
CREATE OR REPLACE VIEW v_kode_referral_lengkap WITH (security_invoker = true) AS
SELECT kr.id_kode, kr.kode, kr.id_client, c.username_tiktok AS pemilik, c.no_whatsapp, kr.dibuat_pada, kr.aktif,
       s.dipakai_oleh, s.dipakai_di, s.status_kode, pk.tiba_gudang_pada AS paket_teman_tiba,
       v.status AS status_voucher, v.berlaku_sampai, pv.kode_pesanan AS voucher_dipakai_di, pk.diskon_referral AS diskon_teman
FROM kode_referral kr
JOIN client c ON c.id_client = kr.id_client
JOIN v_kode_referral_status s ON s.id_kode = kr.id_kode
LEFT JOIN pesanan pk ON pk.kode_pesanan = s.dipakai_di
LEFT JOIN LATERAL (SELECT vr.id_voucher, vr.status, vr.berlaku_sampai FROM voucher_referral vr WHERE vr.id_kode = kr.id_kode
                   ORDER BY vr.id_voucher DESC LIMIT 1) v ON true
LEFT JOIN pesanan pv ON pv.id_voucher = v.id_voucher;
GRANT SELECT ON v_kode_referral_lengkap TO authenticated;

-- =====================================================================
-- revisi_20_pesanan_manual: staf membuat pesanan manual lewat fn_buat_pesanan
-- =====================================================================
-- Akun staf tidak ikut ditautkan ke client, dan sumber dari publik selalu WEB
DO $$
DECLARE d text := pg_get_functiondef('fn_buat_pesanan'::regproc); d2 text;
BEGIN
  d2 := replace(d, 'NULLIF(trim(p_email),''''), auth.uid())', 'NULLIF(trim(p_email),''''), CASE WHEN fn_peran_aktif() IS NULL THEN auth.uid() END)');
  d2 := replace(d2, 'VALUES (v_kode, v_client, p_sumber,', 'VALUES (v_kode, v_client, CASE WHEN fn_peran_aktif() IS NULL THEN ''WEB'' ELSE COALESCE(p_sumber, ''MANUAL'') END,');
  IF d2 = d OR position('fn_peran_aktif() IS NULL THEN auth.uid()' in d2) = 0 OR position('ELSE COALESCE(p_sumber' in d2) = 0 THEN
    RAISE EXCEPTION 'pola fn_buat_pesanan tidak ditemukan';
  END IF;
  EXECUTE d2;
END $$;

-- =====================================================================
-- revisi_21_item_gambar: gambar kartu di daftar Item pesanan
-- =====================================================================
CREATE OR REPLACE VIEW v_item_pesanan WITH (security_invoker = true) AS
SELECT b.id_pesanan, b.no_baris, p.kode_pesanan, c.username_tiktok,
       COALESCE(pw.kode_produk, 'CUSTOM') AS kode_produk, COALESCE(pr.nama_produk, 'Custom CO') AS nama_produk,
       COALESCE(sh.nama_shipper, 'CiG Logistics') AS distributor, t.nama_toko, b.qty, b.harga_satuan,
       b.qty * b.harga_satuan AS subtotal, b.modal_satuan, b.qty * b.modal_satuan AS modal_total,
       b.qty * (b.harga_satuan - b.modal_satuan) AS profit, ck.no_order_shipper, bt.kode_batch,
       b.status, b.kondisi, b.diperbarui_pada, b.catatan, b.tautan_custom, b.harga_rmb_custom, b.wajib_lunas,
       COALESCE(pw.tautan, b.tautan_custom) AS link_produk, pm.nama_promo, pw.url_gambar
FROM baris_pesanan b
JOIN pesanan p ON p.id_pesanan = b.id_pesanan
JOIN client c ON c.id_client = p.id_client
LEFT JOIN penawaran pw ON pw.id_penawaran = b.id_penawaran
LEFT JOIN produk pr ON pr.id_produk = pw.id_produk
LEFT JOIN shipper sh ON sh.id_shipper = pw.id_shipper
LEFT JOIN toko t ON t.id_toko = pw.id_toko
LEFT JOIN checkout_toko ck ON ck.id_checkout = b.id_checkout
LEFT JOIN batch bt ON bt.id_batch = b.id_batch
LEFT JOIN promo pm ON pm.id_promo = b.id_promo;

-- =====================================================================
-- revisi_22_kurs_live: kurs CNY ke IDR otomatis (pengganti GOOGLEFINANCE di Google Sheets)
-- =====================================================================
-- Ambil kurs dari api.frankfurter.app (data ECB), cadangan open.er-api.com.
-- Baris baru di parameter (berversi) hanya bila nilainya berubah. Dipanggil pg_cron tiap hari dan tombol staf.
CREATE OR REPLACE FUNCTION fn_perbarui_kurs_live()
RETURNS numeric LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, extensions SET statement_timeout = '30s' AS $$
DECLARE r record; v numeric; lama numeric := fn_param('KURS_CNY_LIVE');
BEGIN
  IF auth.uid() IS NOT NULL AND COALESCE(fn_peran_aktif(), '') NOT IN ('OWNER', 'PROCUREMENT') THEN
    RAISE EXCEPTION 'Hanya Owner atau Procurement yang dapat memperbarui kurs';
  END IF;
  PERFORM http_set_curlopt('CURLOPT_TIMEOUT', '10');
  BEGIN
    SELECT * INTO r FROM http_get('https://api.frankfurter.app/latest?from=CNY&to=IDR');
    IF r.status = 200 THEN v := (r.content::jsonb #>> '{rates,IDR}')::numeric; END IF;
  EXCEPTION WHEN OTHERS THEN v := NULL;
  END;
  IF v IS NULL THEN
    SELECT * INTO r FROM http_get('https://open.er-api.com/v6/latest/CNY');
    IF r.status = 200 THEN v := (r.content::jsonb #>> '{rates,IDR}')::numeric; END IF;
  END IF;
  IF v IS NULL OR v < 1000 OR v > 10000 THEN
    RAISE EXCEPTION 'Kurs CNY tidak bisa diambil (nilai %)', v;
  END IF;
  v := round(v, 2);
  IF lama IS DISTINCT FROM v THEN
    INSERT INTO parameter (nama_parameter, nilai, berlaku_mulai, ditetapkan_oleh) VALUES ('KURS_CNY_LIVE', v, now(), fn_staf_aktif());
  END IF;
  RETURN v;
END $$;
REVOKE EXECUTE ON FUNCTION fn_perbarui_kurs_live() FROM public, anon;
GRANT EXECUTE ON FUNCTION fn_perbarui_kurs_live() TO authenticated;
SELECT cron.schedule('kurs-cny-live', '0 1 * * *', 'SELECT public.fn_perbarui_kurs_live()');   -- 08.00 WIB

-- =====================================================================
-- revisi_23_email: email otomatis seperti Apps Script (MailApp), lewat API Brevo
-- =====================================================================
-- Pengaturan email (OWNER saja). API key disimpan di Supabase Vault dengan nama 'brevo_api_key'.
CREATE TABLE IF NOT EXISTS pengaturan_email (
  kunci varchar(30) PRIMARY KEY CHECK (kunci IN ('AKTIF', 'EMAIL_PENGIRIM', 'NAMA_PENGIRIM', 'EMAIL_ADMIN', 'NOTIF_ADMIN', 'URL_SITUS')),
  nilai text
);
INSERT INTO pengaturan_email (kunci, nilai) VALUES
  ('AKTIF', 'false'), ('EMAIL_PENGIRIM', NULL), ('NAMA_PENGIRIM', 'MawriCards'), ('EMAIL_ADMIN', NULL),
  ('NOTIF_ADMIN', 'true'), ('URL_SITUS', 'https://marimoria.github.io/MawriCards/')
ON CONFLICT (kunci) DO NOTHING;
ALTER TABLE pengaturan_email ENABLE ROW LEVEL SECURITY;
CREATE POLICY pengaturan_email_owner ON pengaturan_email FOR ALL TO authenticated
  USING ((SELECT fn_peran_aktif()) = 'OWNER') WITH CHECK ((SELECT fn_peran_aktif()) = 'OWNER');
GRANT SELECT, UPDATE ON pengaturan_email TO authenticated;

CREATE OR REPLACE FUNCTION fn_email_cfg(p_kunci text) RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS
$$ SELECT nilai FROM pengaturan_email WHERE kunci = p_kunci $$;
REVOKE EXECUTE ON FUNCTION fn_email_cfg(text) FROM public, anon, authenticated;

-- Antrian (outbox): isi email dibuat saat dikirim, jadi total pesanan sudah lengkap
CREATE TABLE IF NOT EXISTS antrian_email (
  id_email bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  jenis varchar(20) NOT NULL CHECK (jenis IN ('PESANAN_MASUK', 'ORDER_BARU_ADMIN', 'KONFIRMASI', 'BAYAR_MASUK_ADMIN', 'BAYAR_DITERIMA', 'PELUNASAN', 'RINGKASAN_ADMIN', 'UJI')),
  id_pesanan int REFERENCES pesanan(id_pesanan) ON DELETE CASCADE,
  id_pembayaran int REFERENCES pembayaran(id_pembayaran) ON DELETE CASCADE,
  dibuat_pada timestamptz NOT NULL DEFAULT now(),
  status varchar(10) NOT NULL DEFAULT 'MENUNGGU' CHECK (status IN ('MENUNGGU', 'TERKIRIM', 'GAGAL', 'DILEWATI')),
  penerima text, subjek text, percobaan int NOT NULL DEFAULT 0, terkirim_pada timestamptz, keterangan text
);
CREATE INDEX IF NOT EXISTS idx_antrian_email_status ON antrian_email (status, dibuat_pada);
ALTER TABLE antrian_email ENABLE ROW LEVEL SECURITY;
CREATE POLICY antrian_email_baca_owner ON antrian_email FOR SELECT TO authenticated USING ((SELECT fn_peran_aktif()) = 'OWNER');
GRANT SELECT ON antrian_email TO authenticated;

CREATE OR REPLACE FUNCTION fn_format_rp(n numeric) RETURNS text LANGUAGE sql IMMUTABLE AS
$$ SELECT 'Rp' || replace(to_char(round(COALESCE(n, 0)), 'FM999G999G999G990'), ',', '.') $$;

-- ---------- pemicu antrian ----------
CREATE OR REPLACE FUNCTION trg_pesanan_email() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    INSERT INTO antrian_email (jenis, id_pesanan) VALUES ('PESANAN_MASUK', NEW.id_pesanan), ('ORDER_BARU_ADMIN', NEW.id_pesanan);
  ELSE
    IF OLD.dikonfirmasi_pada IS NULL AND NEW.dikonfirmasi_pada IS NOT NULL THEN
      INSERT INTO antrian_email (jenis, id_pesanan) VALUES ('KONFIRMASI', NEW.id_pesanan);
    END IF;
    IF OLD.tiba_gudang_pada IS NULL AND NEW.tiba_gudang_pada IS NOT NULL THEN
      INSERT INTO antrian_email (jenis, id_pesanan) VALUES ('PELUNASAN', NEW.id_pesanan);
    END IF;
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS email_pesanan ON pesanan;
CREATE TRIGGER email_pesanan AFTER INSERT OR UPDATE OF dikonfirmasi_pada, tiba_gudang_pada ON pesanan
  FOR EACH ROW EXECUTE FUNCTION trg_pesanan_email();

CREATE OR REPLACE FUNCTION trg_pembayaran_email() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    INSERT INTO antrian_email (jenis, id_pesanan, id_pembayaran) VALUES ('BAYAR_MASUK_ADMIN', NEW.id_pesanan, NEW.id_pembayaran);
  ELSIF NEW.status_verifikasi = 'TERVERIFIKASI' AND OLD.status_verifikasi IS DISTINCT FROM 'TERVERIFIKASI' THEN
    INSERT INTO antrian_email (jenis, id_pesanan, id_pembayaran) VALUES ('BAYAR_DITERIMA', NEW.id_pesanan, NEW.id_pembayaran);
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS email_pembayaran ON pembayaran;
CREATE TRIGGER email_pembayaran AFTER INSERT OR UPDATE OF status_verifikasi ON pembayaran
  FOR EACH ROW EXECUTE FUNCTION trg_pembayaran_email();

-- ---------- isi email ----------
CREATE OR REPLACE FUNCTION fn_isi_email(a antrian_email, OUT penerima text, OUT subjek text, OUT teks text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE
  p record; b record; d record; x record;
  situs text := COALESCE(fn_email_cfg('URL_SITUS'), '');
  admin text := CASE WHEN fn_email_cfg('NOTIF_ADMIN') = 'true' THEN NULLIF(trim(fn_email_cfg('EMAIL_ADMIN')), '') END;
  wa4 text; lunas boolean; daftar text := ''; habis text := ''; n int := 0;
BEGIN
  IF a.id_pesanan IS NOT NULL THEN
    SELECT * INTO p FROM v_pesanan_lengkap WHERE id_pesanan = a.id_pesanan;
    wa4 := right(p.no_whatsapp, 4);
  END IF;
  IF a.id_pembayaran IS NOT NULL THEN SELECT * INTO b FROM pembayaran WHERE id_pembayaran = a.id_pembayaran; END IF;

  IF a.jenis = 'PESANAN_MASUK' THEN
    penerima := p.email; subjek := 'Pesanan MawriCards ' || p.kode_pesanan || ' diterima';
    teks := 'Halo ' || p.username_tiktok || '! Pesananmu sudah masuk dengan Order ID ' || p.kode_pesanan || E'.\n\n'
      || E'JANGAN transfer dulu ya. Admin cek stok kartunya dulu, lalu kirim total + link pembayaran lewat WhatsApp dan email ini.\n\n'
      || 'Estimasi total: ' || fn_format_rp(p.total_tagihan) || E' (bisa berubah kalau ada kartu yang sudah habis).\n\n'
      || 'Cek status pesanan: ' || situs || '#/cek?kode=' || p.kode_pesanan || '&wa=' || wa4;

  ELSIF a.jenis = 'ORDER_BARU_ADMIN' THEN
    penerima := admin; subjek := '[MawriCards] Order baru ' || p.kode_pesanan || ' dari ' || p.username_tiktok || ': cek stok';
    FOR x IN SELECT * FROM v_item_pesanan WHERE id_pesanan = a.id_pesanan ORDER BY no_baris LOOP
      daftar := daftar || E'\n• ' || CASE WHEN x.kode_produk = 'CUSTOM' THEN 'CUSTOM ¥' || x.harga_rmb_custom || E'\n   ' || x.link_produk
        ELSE x.kode_produk || ' ' || x.nama_produk || ' (' || COALESCE(x.nama_toko, '-') || E')\n   ' || COALESCE(x.link_produk, '') END || ' x' || x.qty;
    END LOOP;
    teks := 'Order ID: ' || p.kode_pesanan || E'\nUsername: ' || p.username_tiktok || ' (sumber ' || p.sumber || E')\n'
      || 'Estimasi total: ' || fn_format_rp(p.total_tagihan) || ', DP: ' || fn_format_rp(p.dp_minimum) || E'\n\nCEK STOK:' || daftar
      || CASE WHEN p.catatan IS NOT NULL THEN E'\n\nCatatan: ' || p.catatan ELSE '' END
      || E'\n\nLangkah: batalkan kartu yang habis, lalu klik "Konfirmasi stok" di detail pesanan:\n' || situs || '#/staf/t/pesanan';

  ELSIF a.jenis = 'KONFIRMASI' THEN
    penerima := p.email;
    FOR x IN SELECT * FROM v_item_pesanan WHERE id_pesanan = a.id_pesanan ORDER BY no_baris LOOP
      IF x.status = 'DIBATALKAN' THEN habis := habis || E'\n• ' || x.kode_produk || ' ' || x.nama_produk;
      ELSIF x.status <> 'DIREFUND' THEN
        n := n + 1;
        daftar := daftar || E'\n• ' || CASE WHEN x.kode_produk = 'CUSTOM' THEN 'Custom CO' ELSE x.kode_produk || ' ' || x.nama_produk END
          || ' x' || x.qty || ' = ' || fn_format_rp(x.subtotal) || CASE WHEN x.nama_promo IS NOT NULL THEN ' (harga promo)' ELSE '' END
          || CASE WHEN x.wajib_lunas THEN ' (bayar lunas)' ELSE '' END;
      END IF;
    END LOOP;
    IF n = 0 THEN
      subjek := 'Pesanan ' || p.kode_pesanan || ': kartu sudah habis';
      teks := 'Halo ' || p.username_tiktok || '! Maaf banget, semua kartu di pesanan MawriCards ' || p.kode_pesanan || E' ternyata sudah habis.\n'
        || habis || E'\n\nKamu belum perlu bayar apa-apa. Kalau mau, aku bisa bantu carikan kartu lain ya.';
    ELSE
      lunas := p.dp_minimum >= p.total_tagihan;
      subjek := 'Pesanan ' || p.kode_pesanan || ' dikonfirmasi: silakan bayar';
      teks := 'Halo ' || p.username_tiktok || E'! Pesanan MawriCards kamu sudah dicek.\nOrder ID: ' || p.kode_pesanan || E'\n\nTersedia:' || daftar
        || CASE WHEN habis <> '' THEN E'\n\nSudah habis (tidak ditagih):' || habis ELSE '' END
        || E'\n\nSubtotal: ' || fn_format_rp(p.subtotal)
        || CASE WHEN p.diskon_referral > 0 THEN E'\nDiskon referral: -' || fn_format_rp(p.diskon_referral) ELSE '' END
        || E'\nTotal: ' || fn_format_rp(p.total_tagihan)
        || E'\nBayar sekarang ' || CASE WHEN lunas THEN '(lunas)' ELSE '(DP minimum)' END || ': ' || fn_format_rp(p.dp_minimum)
        || CASE WHEN lunas THEN '' ELSE E'\nSisanya ' || fn_format_rp(p.total_tagihan - p.dp_minimum) || ' dilunasi setelah kartu tiba di gudang Indonesia.' END
        || E'\n\nBayar lewat QRIS atau transfer, lalu kirim bukti di sini (Order ID sudah terisi):\n'
        || situs || '#/bayar?kode=' || p.kode_pesanan || '&wa=' || wa4 || '&jenis=' || CASE WHEN lunas THEN 'PELUNASAN' ELSE 'DP' END || '&nominal=' || round(p.dp_minimum)
        || CASE WHEN p.batas_bayar_dp IS NOT NULL THEN E'\n\nBatas bayar: ' || to_char(p.batas_bayar_dp AT TIME ZONE 'Asia/Jakarta', 'DD-MM-YYYY HH24:MI') || ' WIB. Lewat dari itu pesanan bisa dibatalkan ya.' ELSE '' END;
    END IF;

  ELSIF a.jenis = 'BAYAR_MASUK_ADMIN' THEN
    penerima := admin; subjek := '[MawriCards] Pembayaran masuk: ' || p.kode_pesanan || ' ' || fn_format_rp(b.nominal) || ' (' || b.jenis || ')';
    teks := 'Order ID: ' || p.kode_pesanan || E'\nUsername: ' || p.username_tiktok || E'\nJenis: ' || b.jenis || E'\nNominal: ' || fn_format_rp(b.nominal)
      || E'\nMetode: ' || COALESCE(b.metode, '-') || E'\nPengirim: ' || COALESCE(b.nama_pengirim, '-')
      || E'\n\nCek bukti lalu klik Verifikasi:\n' || situs || '#/staf/t/pembayaran';

  ELSIF a.jenis = 'BAYAR_DITERIMA' THEN
    penerima := p.email; subjek := 'Pembayaran ' || p.kode_pesanan || ' diterima';
    teks := 'Halo ' || p.username_tiktok || '! Pembayaran ' || b.jenis || ' sebesar ' || fn_format_rp(b.nominal) || ' untuk pesanan ' || p.kode_pesanan
      || E' sudah kami terima. Terima kasih!\n\n'
      || CASE WHEN p.sisa_tagihan > 0 THEN 'Sisa tagihan: ' || fn_format_rp(p.sisa_tagihan) || ', dibayar setelah kartu tiba di gudang Indonesia. Kami kabari lagi ya.'
         ELSE 'Pesanan sudah LUNAS. Link Shopee untuk ongkir dikirim setelah kartu siap dikirim.' END
      || E'\n\nCek status pesanan: ' || situs || '#/cek?kode=' || p.kode_pesanan || '&wa=' || wa4;

  ELSIF a.jenis = 'PELUNASAN' THEN
    IF p.sisa_tagihan <= 0 THEN RETURN; END IF;     -- sudah lunas: tidak perlu tagihan
    penerima := p.email; subjek := 'Pesanan ' || p.kode_pesanan || ' tiba di gudang Indonesia: tagihan pelunasan';
    teks := 'Halo ' || p.username_tiktok || '! Kartu pesanan MawriCards ' || p.kode_pesanan || E' sudah tiba di gudang Indonesia.\n\n'
      || 'Total: ' || fn_format_rp(p.total_tagihan) || E'\nSudah dibayar: ' || fn_format_rp(p.dibayar)
      || CASE WHEN p.denda > 0 THEN E'\nDenda telat: ' || fn_format_rp(p.denda) ELSE '' END
      || E'\nSisa pelunasan: ' || fn_format_rp(p.sisa_tagihan)
      || CASE WHEN p.batas_pelunasan IS NOT NULL THEN E'\nBatas pelunasan: ' || to_char(p.batas_pelunasan, 'DD-MM-YYYY') || ' (lewat dari itu ada denda per hari).' ELSE '' END
      || E'\n\nKirim bukti transfer di sini:\n' || situs || '#/bayar?kode=' || p.kode_pesanan || '&wa=' || wa4 || '&jenis=PELUNASAN&nominal=' || round(p.sisa_tagihan)
      || E'\n\nSetelah lunas, kami kirim link Shopee untuk ongkir ke rumahmu ya.';

  ELSIF a.jenis = 'RINGKASAN_ADMIN' THEN
    penerima := admin; subjek := '[MawriCards] Ringkasan harian ' || to_char(now() AT TIME ZONE 'Asia/Jakarta', 'DD-MM-YYYY');
    SELECT * INTO d FROM v_dashboard;
    SELECT string_agg(kode_pesanan || ' (' || username_tiktok || ')', ', ') INTO daftar FROM v_pesanan_lengkap WHERE progres_pesanan = 'MENUNGGU_KONFIRMASI';
    SELECT string_agg(kode_pesanan || ' (' || username_tiktok || ')', ', ') INTO habis FROM v_pesanan_lengkap
      WHERE progres_pesanan = 'MENUNGGU_PEMBAYARAN' AND batas_bayar_dp < now() AND dibayar <= 0;
    teks := 'Pesanan berjalan: ' || d.pesanan_berjalan || E'\nMenunggu konfirmasi stok: ' || COALESCE(daftar, '-')
      || E'\nPembayaran belum dicek: ' || d.pembayaran_belum_dicek || E'\nLewat batas bayar DP: ' || COALESCE(habis, '-')
      || E'\nKartu siap checkout: ' || d.kartu_siap_checkout || E'\nPesanan siap kirim: ' || d.pesanan_siap_kirim
      || E'\n\nOmzet: ' || fn_format_rp(d.omzet) || E'\nDana masuk: ' || fn_format_rp(d.dana_masuk) || E'\nSisa tagihan: ' || fn_format_rp(d.sisa_tagihan)
      || E'\n\nDashboard: ' || situs || '#/staf';
    IF COALESCE(daftar, habis) IS NULL AND d.pembayaran_belum_dicek = 0 AND d.kartu_siap_checkout = 0 AND d.pesanan_siap_kirim = 0 THEN
      penerima := NULL;   -- tidak ada yang perlu dikerjakan: tidak kirim
    END IF;

  ELSIF a.jenis = 'UJI' THEN
    penerima := admin; subjek := '[MawriCards] Email uji';
    teks := E'Email otomatis MawriCards sudah tersambung.\n\nDashboard: ' || situs || '#/staf';
  END IF;
  penerima := NULLIF(trim(penerima), '');
END $$;
REVOKE EXECUTE ON FUNCTION fn_isi_email(antrian_email) FROM public, anon, authenticated;

-- ---------- pengirim (pg_cron tiap menit) ----------
CREATE OR REPLACE FUNCTION fn_kirim_antrian_email(p_maks int DEFAULT 20) RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, extensions SET statement_timeout = '55s' AS $$
DECLARE a antrian_email; isi record; kunci text; res record; html text; n int := 0;
BEGIN
  IF COALESCE(fn_email_cfg('AKTIF'), 'false') <> 'true' THEN RETURN 0; END IF;
  SELECT decrypted_secret INTO kunci FROM vault.decrypted_secrets WHERE name = 'brevo_api_key' LIMIT 1;
  IF kunci IS NULL OR fn_email_cfg('EMAIL_PENGIRIM') IS NULL THEN RETURN 0; END IF;
  -- antrian lama (mis. dari sebelum email diaktifkan) tidak dikirim
  UPDATE antrian_email SET status = 'DILEWATI', keterangan = 'Lebih dari 1 hari di antrian'
   WHERE status = 'MENUNGGU' AND dibuat_pada < now() - interval '1 day';
  PERFORM http_set_curlopt('CURLOPT_TIMEOUT', '10');
  FOR a IN SELECT * FROM antrian_email WHERE status = 'MENUNGGU' AND dibuat_pada < now() - interval '20 seconds'
            ORDER BY id_email LIMIT p_maks FOR UPDATE SKIP LOCKED LOOP
    SELECT * INTO isi FROM fn_isi_email(a);
    IF isi.penerima IS NULL OR isi.teks IS NULL THEN
      UPDATE antrian_email SET status = 'DILEWATI', keterangan = 'Tidak ada alamat email atau tidak perlu dikirim' WHERE id_email = a.id_email;
      CONTINUE;
    END IF;
    html := '<div style="font-family:Arial,sans-serif;font-size:14px;color:#262626;line-height:1.5">'
      || regexp_replace(replace(replace(replace(isi.teks, '&', '&amp;'), '<', '&lt;'), E'\n', '<br>'), '(https?://[^\s<]+)', '<a href="\1">\1</a>', 'g') || '</div>';
    BEGIN
      SELECT * INTO res FROM http(('POST', 'https://api.brevo.com/v3/smtp/email', ARRAY[http_header('api-key', kunci), http_header('accept', 'application/json')],
        'application/json', jsonb_build_object(
          'sender', jsonb_build_object('name', COALESCE(fn_email_cfg('NAMA_PENGIRIM'), 'MawriCards'), 'email', fn_email_cfg('EMAIL_PENGIRIM')),
          'to', jsonb_build_array(jsonb_build_object('email', isi.penerima)),
          'subject', isi.subjek, 'textContent', isi.teks, 'htmlContent', html)::text)::http_request);
      IF res.status BETWEEN 200 AND 299 THEN
        UPDATE antrian_email SET status = 'TERKIRIM', terkirim_pada = now(), penerima = isi.penerima, subjek = isi.subjek, percobaan = percobaan + 1, keterangan = NULL
         WHERE id_email = a.id_email;
        n := n + 1;
      ELSE
        UPDATE antrian_email SET percobaan = percobaan + 1, penerima = isi.penerima, subjek = isi.subjek, keterangan = 'HTTP ' || res.status || ': ' || left(res.content, 300),
               status = CASE WHEN percobaan + 1 >= 3 THEN 'GAGAL' ELSE 'MENUNGGU' END WHERE id_email = a.id_email;
      END IF;
    EXCEPTION WHEN OTHERS THEN
      UPDATE antrian_email SET percobaan = percobaan + 1, keterangan = left(SQLERRM, 300),
             status = CASE WHEN percobaan + 1 >= 3 THEN 'GAGAL' ELSE 'MENUNGGU' END WHERE id_email = a.id_email;
    END;
  END LOOP;
  RETURN n;
END $$;
REVOKE EXECUTE ON FUNCTION fn_kirim_antrian_email(int) FROM public, anon, authenticated;

-- Tombol staf: simpan API key Brevo ke Vault + kirim email uji (OWNER saja)
CREATE OR REPLACE FUNCTION fn_simpan_kunci_email(p_kunci text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v uuid;
BEGIN
  IF fn_peran_aktif() IS DISTINCT FROM 'OWNER' THEN RAISE EXCEPTION 'Hanya Owner yang dapat mengubah API key email'; END IF;
  IF NULLIF(trim(p_kunci), '') IS NULL THEN RAISE EXCEPTION 'API key kosong'; END IF;
  SELECT id INTO v FROM vault.secrets WHERE name = 'brevo_api_key';
  IF v IS NULL THEN PERFORM vault.create_secret(trim(p_kunci), 'brevo_api_key', 'API key Brevo untuk email MawriCards');
  ELSE PERFORM vault.update_secret(v, trim(p_kunci)); END IF;
END $$;
REVOKE EXECUTE ON FUNCTION fn_simpan_kunci_email(text) FROM public, anon;
GRANT EXECUTE ON FUNCTION fn_simpan_kunci_email(text) TO authenticated;

CREATE OR REPLACE FUNCTION fn_status_email() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF fn_peran_aktif() IS DISTINCT FROM 'OWNER' THEN RAISE EXCEPTION 'Hanya Owner'; END IF;
  RETURN jsonb_build_object('ada_kunci', EXISTS (SELECT 1 FROM vault.secrets WHERE name = 'brevo_api_key'));
END $$;
REVOKE EXECUTE ON FUNCTION fn_status_email() FROM public, anon;
GRANT EXECUTE ON FUNCTION fn_status_email() TO authenticated;

CREATE OR REPLACE FUNCTION fn_email_uji() RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF fn_peran_aktif() IS DISTINCT FROM 'OWNER' THEN RAISE EXCEPTION 'Hanya Owner'; END IF;
  IF COALESCE(fn_email_cfg('AKTIF'), 'false') <> 'true' THEN RAISE EXCEPTION 'Aktifkan email dulu'; END IF;
  INSERT INTO antrian_email (jenis, dibuat_pada) VALUES ('UJI', now() - interval '1 minute');
  RETURN fn_kirim_antrian_email(5);
END $$;
REVOKE EXECUTE ON FUNCTION fn_email_uji() FROM public, anon;
GRANT EXECUTE ON FUNCTION fn_email_uji() TO authenticated;

SELECT cron.schedule('kirim-email', '* * * * *', 'SELECT public.fn_kirim_antrian_email()');
SELECT cron.schedule('ringkasan-harian-email', '0 1 * * *', $c$INSERT INTO public.antrian_email (jenis) VALUES ('RINGKASAN_ADMIN')$c$);

-- =====================================================================
-- revisi_24_kunci_email_dashboard: API key Brevo hanya diisi lewat Supabase Dashboard (Vault), tidak lewat situs
-- =====================================================================
REVOKE EXECUTE ON FUNCTION fn_simpan_kunci_email(text) FROM public, anon, authenticated;
COMMENT ON FUNCTION fn_simpan_kunci_email(text) IS 'Tidak dipakai situs sejak revisi_24. Simpan API key lewat Dashboard > Vault dengan nama brevo_api_key.';
