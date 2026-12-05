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
