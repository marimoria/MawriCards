-- 13_uji_pengujian.sql  —  bukti pengujian yang bisa dijalankan ulang di SQL Editor (migrasi revisi_25_uji_pengujian)
-- Cara pakai:  SELECT * FROM uji.alur_valid();      -- 4 langkah alur pesanan yang benar harus DITERIMA
--              SELECT * FROM uji.aturan_ditolak();  -- 4 pelanggaran aturan bisnis harus DITOLAK database
-- Setiap uji memakai data dummy (pony.fan01, uji.blacklist) di dalam sub-transaksi yang selalu di-rollback,
-- jadi tidak ada baris yang tertinggal. Hanya bisa dijalankan dari SQL Editor (tidak dibuka ke anon/authenticated).
BEGIN;
CREATE SCHEMA IF NOT EXISTS uji;
REVOKE ALL ON SCHEMA uji FROM PUBLIC;

-- Uji alur valid: semua perubahan dibatalkan (rollback) di akhir, database tidak berubah
CREATE OR REPLACE FUNCTION uji.alur_valid()
RETURNS TABLE (no INT, pengujian TEXT, hasil TEXT, status TEXT)
LANGUAGE plpgsql SET search_path = public AS $$
#variable_conflict use_column
DECLARE
    v_kode TEXT; v_id INT; v_dp NUMERIC; v_pay TEXT; t RECORD; c RECORD;
    a TEXT[] := '{}'; h TEXT[] := '{}'; s TEXT[] := '{}';
BEGIN
    BEGIN
        -- 1. Client memesan 2 produk katalog lewat RPC situs
        v_kode := fn_buat_pesanan('pony.fan01', 'Pony Fan', '081200000001', NULL, NULL,
                                  '[{"kode":"MC-0001","qty":1},{"kode":"MC-0003","qty":1}]');
        SELECT id_pesanan INTO v_id FROM pesanan WHERE kode_pesanan = v_kode;
        SELECT count(*) AS n, min(status) AS st INTO t FROM baris_pesanan WHERE id_pesanan = v_id;
        a := a || 'Client pesan lewat fn_buat_pesanan'::text;
        h := h || (v_kode || ' · ' || t.n || ' baris ' || t.st);
        s := s || CASE WHEN t.n = 2 AND t.st = 'MENUNGGU_KONFIRMASI' THEN 'DITERIMA ✓' ELSE 'GAGAL' END;

        -- 2. CS konfirmasi stok, client kirim bukti DP, staf verifikasi
        PERFORM fn_konfirmasi_pesanan(v_kode);
        SELECT dp_minimum INTO v_dp FROM v_pesanan_tagihan WHERE id_pesanan = v_id;
        v_pay := fn_kirim_pembayaran(v_kode, '0001', 'DP', v_dp, 'BCA', 'Pony Fan', v_kode || '/bukti-dp.jpg');
        UPDATE pembayaran SET status_verifikasi = 'TERVERIFIKASI' WHERE kode_pembayaran = v_pay;
        SELECT count(*) FILTER (WHERE status = 'SIAP_CHECKOUT') AS siap, count(*) AS n INTO t
          FROM baris_pesanan WHERE id_pesanan = v_id;
        a := a || 'Staf verifikasi pembayaran DP'::text;
        h := h || (v_pay || ' TERVERIFIKASI · ' || t.siap || '/' || t.n || ' baris SIAP_CHECKOUT');
        s := s || CASE WHEN t.siap = t.n THEN 'DITERIMA ✓' ELSE 'GAGAL' END;

        -- 3. Baca view tagihan
        SELECT * INTO t FROM v_pesanan_tagihan WHERE id_pesanan = v_id;
        a := a || 'Baca view v_pesanan_tagihan'::text;
        h := h || ('total ' || t.total_tagihan || ' · DP ' || t.dp_minimum || ' · dibayar ' || t.dibayar
                   || ' · sisa ' || t.sisa_tagihan);
        s := s || CASE WHEN t.dibayar = v_dp AND t.sisa_tagihan = t.total_tagihan - t.dibayar THEN 'DITERIMA ✓' ELSE 'GAGAL' END;

        -- 4. Cek status tanpa login (kode + 4 digit WA)
        SELECT * INTO c FROM fn_cek_pesanan(v_kode, '0001');
        a := a || 'Cek status lewat fn_cek_pesanan'::text;
        h := h || (c.kode_pesanan || ' · ' || c.progres || ' · ' || c.status_bayar);
        s := s || CASE WHEN c.kode_pesanan IS NOT NULL THEN 'DITERIMA ✓' ELSE 'GAGAL' END;

        RAISE EXCEPTION USING ERRCODE = 'UJ001', MESSAGE = 'rollback uji';
    EXCEPTION
        WHEN SQLSTATE 'UJ001' THEN NULL;
        WHEN OTHERS THEN a := a || 'Error tak terduga'::text; h := h || SQLERRM; s := s || 'GAGAL'::text;
    END;
    RETURN QUERY SELECT i::int, a[i], h[i], s[i] FROM generate_subscripts(a, 1) i;
END $$;

-- Uji aturan bisnis: setiap data salah harus ditolak database. Tiap kasus dibatalkan (rollback).
CREATE OR REPLACE FUNCTION uji.aturan_ditolak()
RETURNS TABLE (no INT, pengujian TEXT, pesan_database TEXT, status TEXT)
LANGUAGE plpgsql SET search_path = public AS $$
#variable_conflict use_column
DECLARE
    v_kode TEXT; v_id INT; v_ck INT; v_dp NUMERIC; v_pay TEXT; v_staf INT; v_auth UUID;
    a TEXT[] := '{}'; h TEXT[] := '{}'; s TEXT[] := '{}';
BEGIN
    -- 1. BR-22: client BLACKLIST memesan
    a := a || 'Client BLACKLIST memesan'::text;
    BEGIN
        INSERT INTO client (username_tiktok, nama_penerima, no_whatsapp, status, alasan_blacklist)
        VALUES ('uji.blacklist', 'Uji Blacklist', '081200000002', 'BLACKLIST', 'Data uji');
        PERFORM fn_buat_pesanan('uji.blacklist', 'Uji Blacklist', '081200000002', NULL, NULL, '[{"kode":"MC-0001","qty":1}]');
        RAISE EXCEPTION USING ERRCODE = 'UJ002', MESSAGE = 'tidak ditolak';
    EXCEPTION WHEN OTHERS THEN
        h := h || SQLERRM; s := s || CASE WHEN SQLERRM LIKE 'BR-22%' THEN 'DITOLAK ✓' ELSE 'GAGAL' END;
    END;

    -- 2. BR-14: checkout baris yang belum dibayar
    a := a || 'Checkout baris belum dibayar'::text;
    BEGIN
        v_kode := fn_buat_pesanan('pony.fan01', 'Pony Fan', '081200000001', NULL, NULL, '[{"kode":"MC-0001","qty":1}]');
        INSERT INTO checkout_toko (id_shipper) SELECT id_shipper FROM shipper WHERE nama_shipper = 'CiG Logistics'
          RETURNING id_checkout INTO v_ck;
        UPDATE baris_pesanan SET id_checkout = v_ck
         WHERE id_pesanan = (SELECT id_pesanan FROM pesanan WHERE kode_pesanan = v_kode);
        RAISE EXCEPTION USING ERRCODE = 'UJ002', MESSAGE = 'tidak ditolak';
    EXCEPTION WHEN OTHERS THEN
        h := h || SQLERRM; s := s || CASE WHEN SQLERRM LIKE 'BR-14%' THEN 'DITOLAK ✓' ELSE 'GAGAL' END;
    END;

    -- 3. BR-15: baris CiG masuk checkout shipper lain (Celine)
    a := a || 'Baris CiG ke checkout Celine'::text;
    BEGIN
        v_kode := fn_buat_pesanan('pony.fan01', 'Pony Fan', '081200000001', NULL, NULL, '[{"kode":"MC-0001","qty":1}]');
        SELECT id_pesanan INTO v_id FROM pesanan WHERE kode_pesanan = v_kode;
        PERFORM fn_konfirmasi_pesanan(v_kode);
        SELECT dp_minimum INTO v_dp FROM v_pesanan_tagihan WHERE id_pesanan = v_id;
        v_pay := fn_kirim_pembayaran(v_kode, '0001', 'DP', v_dp, 'BCA', 'Pony Fan', v_kode || '/bukti-dp.jpg');
        UPDATE pembayaran SET status_verifikasi = 'TERVERIFIKASI' WHERE kode_pembayaran = v_pay;
        INSERT INTO checkout_toko (id_shipper) SELECT id_shipper FROM shipper WHERE nama_shipper = 'Celine'
          RETURNING id_checkout INTO v_ck;
        UPDATE baris_pesanan SET id_checkout = v_ck WHERE id_pesanan = v_id;
        RAISE EXCEPTION USING ERRCODE = 'UJ002', MESSAGE = 'tidak ditolak';
    EXCEPTION WHEN OTHERS THEN
        h := h || SQLERRM; s := s || CASE WHEN SQLERRM LIKE 'BR-15%' THEN 'DITOLAK ✓' ELSE 'GAGAL' END;
    END;

    -- 4. BR-60: staf CS mengoreksi pembayaran yang sudah diverifikasi
    a := a || 'CS koreksi verifikasi lama'::text;
    BEGIN
        v_kode := fn_buat_pesanan('pony.fan01', 'Pony Fan', '081200000001', NULL, NULL, '[{"kode":"MC-0001","qty":1}]');
        SELECT id_pesanan INTO v_id FROM pesanan WHERE kode_pesanan = v_kode;
        PERFORM fn_konfirmasi_pesanan(v_kode);
        SELECT dp_minimum INTO v_dp FROM v_pesanan_tagihan WHERE id_pesanan = v_id;
        v_pay := fn_kirim_pembayaran(v_kode, '0001', 'DP', v_dp, 'BCA', 'Pony Fan', v_kode || '/bukti-dp.jpg');
        UPDATE pembayaran SET status_verifikasi = 'TERVERIFIKASI' WHERE kode_pembayaran = v_pay;
        -- login sebagai staf berperan CS (sementara, ikut dibatalkan)
        SELECT id_staf, auth_user_id INTO v_staf, v_auth FROM staf WHERE auth_user_id IS NOT NULL AND aktif LIMIT 1;
        UPDATE staf SET peran = 'CS' WHERE id_staf = v_staf;
        PERFORM set_config('request.jwt.claims', json_build_object('sub', v_auth, 'role', 'authenticated')::text, true);
        UPDATE pembayaran SET status_verifikasi = 'DITOLAK' WHERE kode_pembayaran = v_pay;
        RAISE EXCEPTION USING ERRCODE = 'UJ002', MESSAGE = 'tidak ditolak';
    EXCEPTION WHEN OTHERS THEN
        h := h || SQLERRM; s := s || CASE WHEN SQLERRM LIKE 'BR-60%' THEN 'DITOLAK ✓' ELSE 'GAGAL' END;
    END;

    RETURN QUERY SELECT i::int, a[i], h[i], s[i] FROM generate_subscripts(a, 1) i;
END $$;

REVOKE EXECUTE ON FUNCTION uji.alur_valid(), uji.aturan_ditolak() FROM PUBLIC, anon, authenticated;
COMMIT;
