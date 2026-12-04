-- 00_arsip_fase3.sql
-- Memindahkan seluruh objek rancangan Fase 3 (32 tabel beserta datanya, 4 view, sequence dan fungsi trigger)
-- dari schema public ke schema arsip_fase3. Tidak ada data yang dihapus; schema arsip tidak dibuka ke API.
-- Untuk mengembalikan: ALTER TABLE arsip_fase3.<nama> SET SCHEMA public;
BEGIN;
CREATE SCHEMA IF NOT EXISTS arsip_fase3;
REVOKE ALL ON SCHEMA arsip_fase3 FROM PUBLIC, anon, authenticated;

DO $$
DECLARE
    r RECORD;
BEGIN
    FOR r IN SELECT viewname FROM pg_views WHERE schemaname = 'public'
             AND viewname IN ('v_produk','v_status_pesanan','v_cakupan_bayar','v_laba_parcel') LOOP
        EXECUTE format('ALTER VIEW public.%I SET SCHEMA arsip_fase3', r.viewname);
    END LOOP;
    FOR r IN SELECT tablename FROM pg_tables WHERE schemaname = 'public' AND tablename IN (
        'riwayat_baris','riwayat_parcel','riwayat_batch','laporan_staf','transaksi_shopee',
        'refund','pembayaran_pelunasan','pembayaran_dp','penukaran','cek_stok','baris_pesanan',
        'pesanan','parcel','batch_pengadaan','sesi_jastip','penawaran','set_karakter','berisi',
        'set_kartu','kartu_individual','parameter_berversi','tingkat_berat','tingkat_tarif',
        'rubrik_tarif','pembelian_kemasan','client','staf','shipper','distributor','karakter','seri','rarity') LOOP
        EXECUTE format('ALTER TABLE public.%I SET SCHEMA arsip_fase3', r.tablename);
    END LOOP;
    IF to_regclass('public.seq_produk') IS NOT NULL THEN
        ALTER SEQUENCE public.seq_produk SET SCHEMA arsip_fase3;
    END IF;
    FOR r IN SELECT p.oid::regprocedure AS f FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
             WHERE n.nspname = 'public' AND p.proname IN
             ('fn_cek_penawaran_aktif','trg_produk_br01','trg_penawaran_br01','trg_pesanan_br12','fn_cek_dp_50','trg_dp_br22') LOOP
        EXECUTE format('ALTER FUNCTION %s SET SCHEMA arsip_fase3', r.f);
        EXECUTE format('ALTER FUNCTION %s SET search_path = arsip_fase3', r.f);
    END LOOP;
END $$;
COMMIT;
