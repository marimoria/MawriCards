-- 03_functions_views.sql  —  fungsi bantu, perhitungan harga, dan view status turunan
BEGIN;

-- ---------- Parameter & tarif berlaku (BR-12) ----------
CREATE OR REPLACE FUNCTION fn_param(p_nama TEXT, p_waktu TIMESTAMPTZ DEFAULT now())
RETURNS NUMERIC LANGUAGE sql STABLE SET search_path = public AS $$
    SELECT nilai FROM parameter
    WHERE nama_parameter = p_nama AND berlaku_mulai <= p_waktu
    ORDER BY berlaku_mulai DESC LIMIT 1
$$;

CREATE OR REPLACE FUNCTION fn_tarif(p_shipper INT, p_komponen TEXT, p_waktu TIMESTAMPTZ DEFAULT now())
RETURNS NUMERIC LANGUAGE sql STABLE SET search_path = public AS $$
    SELECT nilai FROM tarif_shipper
    WHERE id_shipper = p_shipper AND komponen = p_komponen AND berlaku_mulai <= p_waktu
    ORDER BY berlaku_mulai DESC LIMIT 1
$$;

-- Kurs shipper: kurs manual/tetap bila ada, selain itu kurs live + buffer dibulatkan ke atas Rp10 (BR-08)
CREATE OR REPLACE FUNCTION fn_kurs_shipper(p_shipper INT, p_waktu TIMESTAMPTZ DEFAULT now())
RETURNS NUMERIC LANGUAGE sql STABLE SET search_path = public AS $$
    SELECT COALESCE(fn_tarif(p_shipper, 'KURS', p_waktu),
                                    ceil((fn_param('KURS_CNY_LIVE', p_waktu) + COALESCE(fn_param('KURS_BUFFER', p_waktu), 0)) / 10) * 10)
$$;

-- Modal estimasi per unit (BR-06, BR-07, BR-09)
CREATE OR REPLACE FUNCTION fn_modal_estimasi(p_shipper INT, p_rmb NUMERIC, p_isi INT, p_waktu TIMESTAMPTZ DEFAULT now())
RETURNS NUMERIC LANGUAGE sql STABLE SET search_path = public AS $$
    SELECT round(
            p_rmb * (1 + COALESCE(fn_tarif(p_shipper,'FEE_BELANJA_PERSEN',p_waktu),0) / 100) * fn_kurs_shipper(p_shipper, p_waktu)
        + p_isi * fn_param('BERAT_KARTU_KG', p_waktu) *
                ( COALESCE(fn_tarif(p_shipper,'UDARA_PER_KG',p_waktu),0)
                + COALESCE(fn_tarif(p_shipper,'HANDLING_PER_KG',p_waktu),0)
                + COALESCE(fn_tarif(p_shipper,'LASTMILE_PER_KG',p_waktu),0) )
        + COALESCE(fn_tarif(p_shipper,'FEE_PER_LINK',p_waktu),0)
        + p_isi * COALESCE(fn_tarif(p_shipper,'BIAYA_PER_KARTU',p_waktu),0))
$$;

-- Ongkir tagihan CiG dari berat aktual (BR-17): udara+handling per 0,5 kg, last-mile per 1 kg, minimal 1 kg
CREATE OR REPLACE FUNCTION fn_ongkir_dari_berat(p_shipper INT, p_berat NUMERIC)
RETURNS NUMERIC LANGUAGE sql STABLE SET search_path = public AS $$
    SELECT CASE WHEN p_berat IS NULL THEN NULL ELSE
        ceil(greatest(p_berat, COALESCE(fn_tarif(p_shipper,'MIN_BERAT_KG'),1)) / COALESCE(fn_tarif(p_shipper,'KELIPATAN_BERAT_KG'),0.5))
            * COALESCE(fn_tarif(p_shipper,'KELIPATAN_BERAT_KG'),0.5)
            * (COALESCE(fn_tarif(p_shipper,'UDARA_PER_KG'),0) + COALESCE(fn_tarif(p_shipper,'HANDLING_PER_KG'),0))
        + ceil(greatest(p_berat, COALESCE(fn_tarif(p_shipper,'MIN_BERAT_KG'),1))) * COALESCE(fn_tarif(p_shipper,'LASTMILE_PER_KG'),0)
    END
$$;

-- Harga saran (BR-10, BR-11): sama dengan rumus "Harga Saran" di Katalog Internal
CREATE OR REPLACE FUNCTION fn_harga_saran(p_id_penawaran INT)
RETURNS NUMERIC LANGUAGE plpgsql STABLE SET search_path = public AS $$
DECLARE
    o RECORD; m NUMERIC; z NUMERIC; base NUMERIC; bao NUMERIC; p NUMERIC; pr NUMERIC;
    keep NUMERIC; capa NUMERIC; canda NUMERIC; forca NUMERIC; capb NUMERIC; candb NUMERIC; hasil NUMERIC;
    dp NUMERIC := fn_param('DP_PERSEN') / 100; bulat NUMERIC := fn_param('PEMBULATAN');
BEGIN
    SELECT pw.*, pr_.tipe, pr_.isi_set, pr_.varian, pr_.id_rarity, pr_.id_seri, r.wajib_lunas AS wl_rarity
        INTO o
    FROM penawaran pw JOIN produk pr_ ON pr_.id_produk = pw.id_produk JOIN rarity r ON r.id_rarity = pr_.id_rarity
    WHERE pw.id_penawaran = p_id_penawaran;
    IF NOT FOUND THEN RETURN NULL; END IF;

    m    := fn_modal_estimasi(o.id_shipper, o.harga_rmb, o.isi_set);
    z    := m / dp;
    base := CASE WHEN m * fn_param('MARKUP')/100 > fn_param('PROFIT_MIN') THEN m * (1 + fn_param('MARKUP')/100) ELSE m + fn_param('PROFIT_MIN') END;
    bao  := o.harga_rmb * fn_param('KURS_BAO_LAMA') * CASE WHEN o.harga_rmb < 100 THEN 1.25 ELSE 1.15 END;

    SELECT hp.harga_lama, hp.profit_lama INTO p, pr
    FROM harga_pasar hp
    WHERE hp.tipe = o.tipe AND hp.id_rarity = o.id_rarity AND hp.varian = o.varian
        AND (hp.id_seri = o.id_seri OR hp.id_seri IS NULL)
    ORDER BY hp.id_seri NULLS LAST LIMIT 1;

    IF p IS NULL THEN                                   -- kartu baru tanpa harga lama
        capb  := bao + fn_param('PROFIT_MAKS_BARU');
        candb := greatest(z, base);
        hasil := CASE WHEN candb <= capb THEN candb ELSE greatest(capb, m + fn_param('PROFIT_MIN')) END;
    ELSE
        keep  := m + pr;
        capa  := greatest(p, bao + pr);
        IF o.wl_rarity OR o.varian = 'HIDDEN' THEN       -- kartu wajib lunas: tanpa talangan, diskon dari harga pasar
            hasil := least(greatest(keep, capa * (1 - fn_param('DISKON_LUNAS')/100)), capa);
        ELSE
            canda := greatest(keep, z);
            forca := greatest(keep, 2 * (m - fn_param('TALANGAN_MAKS')));
            hasil := CASE WHEN canda <= capa THEN canda ELSE least(forca, capa) END;
        END IF;
    END IF;
    RETURN ceil(hasil / bulat) * bulat;
END $$;

-- ---------- Katalog ----------
CREATE OR REPLACE VIEW v_penawaran_harga WITH (security_invoker = true) AS
SELECT pw.id_penawaran, pw.kode_produk, pw.id_produk, pr.nama_produk, pr.tipe, pr.isi_set, pr.varian,
              r.kode_rarity, s.lini, s.nomor AS nomor_seri, pr.no_kartu, t.nama_toko, t.platform, sh.nama_shipper,
              pw.id_shipper, pw.harga_rmb, pw.tautan, pw.url_gambar, pw.tampil_publik,
              pr.isi_set * fn_param('BERAT_KARTU_KG')                         AS berat_estimasi_kg,
              fn_modal_estimasi(pw.id_shipper, pw.harga_rmb, pr.isi_set)      AS modal_estimasi,
              fn_harga_saran(pw.id_penawaran)                                 AS harga_saran,
              COALESCE(pw.harga_final, fn_harga_saran(pw.id_penawaran))       AS harga_jual,
              (r.wajib_lunas OR pr.varian = 'HIDDEN')                      AS wajib_lunas,
              COALESCE(tj.terjual, 0)                                      AS terjual,
              pw.stok - COALESCE(tj.terjual, 0)                            AS sisa_stok,
              CASE WHEN pw.status <> 'TERSEDIA' THEN pw.status
                        WHEN pw.stok IS NOT NULL AND pw.stok - COALESCE(tj.terjual,0) <= 0 THEN 'SOLD_OUT'
                        ELSE 'TERSEDIA' END                                     AS status_akhir
FROM penawaran pw
JOIN produk pr  ON pr.id_produk = pw.id_produk
JOIN rarity r   ON r.id_rarity = pr.id_rarity
JOIN seri s     ON s.id_seri = pr.id_seri
JOIN toko t     ON t.id_toko = pw.id_toko
JOIN shipper sh ON sh.id_shipper = pw.id_shipper
LEFT JOIN (SELECT id_penawaran, SUM(qty) AS terjual FROM baris_pesanan
                      WHERE status NOT IN ('DIBATALKAN','DIREFUND') GROUP BY id_penawaran) tj
              ON tj.id_penawaran = pw.id_penawaran;

-- Katalog publik: satu baris per kartu (No. Kartu), listing tersedia termurah (BR-04). Tanpa toko, RMB, dan modal.
-- Dibungkus fungsi SECURITY DEFINER agar pengunjung (anon) tidak perlu akses ke tabel penawaran.
CREATE OR REPLACE FUNCTION fn_katalog_publik()
RETURNS TABLE (kode_produk VARCHAR, nama_produk VARCHAR, tipe VARCHAR, isi_set INT, varian VARCHAR, kode_rarity VARCHAR,
                              lini VARCHAR, nomor_seri INT, karakter TEXT, harga_jual NUMERIC, wajib_lunas BOOLEAN, sisa_stok INT, url_gambar TEXT)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
    SELECT DISTINCT ON (COALESCE(v.no_kartu, v.kode_produk))
                  v.kode_produk, v.nama_produk, v.tipe, v.isi_set, v.varian, v.kode_rarity, v.lini, v.nomor_seri,
                  (SELECT string_agg(k.nama_karakter, ', ' ORDER BY k.nama_karakter)
                        FROM produk_karakter pk JOIN karakter k ON k.id_karakter = pk.id_karakter
                      WHERE pk.id_produk = v.id_produk),
                  v.harga_jual, v.wajib_lunas, v.sisa_stok::int, v.url_gambar
    FROM v_penawaran_harga v
    WHERE v.tampil_publik AND v.status_akhir = 'TERSEDIA'
    ORDER BY COALESCE(v.no_kartu, v.kode_produk), v.harga_jual, v.kode_produk
$$;
CREATE OR REPLACE VIEW v_katalog_publik AS SELECT * FROM fn_katalog_publik();

-- Sisa kuota promo per item (BR-50)
CREATE OR REPLACE VIEW v_promo_sisa WITH (security_invoker = true) AS
SELECT pi.id_promo, p.nama_promo, pi.id_penawaran, pw.kode_produk,
              COALESCE(pi.harga_promo_manual,
                                ceil(v.harga_jual * (1 - p.persen_diskon/100) / fn_param('PEMBULATAN')) * fn_param('PEMBULATAN')) AS harga_promo,
              COALESCE(pi.kuota, p.kuota_default) AS kuota,
              COALESCE(k.terklaim, 0) AS terklaim,
              greatest(0, least(COALESCE(pi.kuota, p.kuota_default), COALESCE(pi.slot_stok, 2147483647)) - COALESCE(k.terklaim,0)) AS sisa,
              pi.boleh_dp, pi.aktif, (now() BETWEEN p.mulai AND p.selesai) AS berjalan
FROM promo_item pi
JOIN promo p ON p.id_promo = pi.id_promo
JOIN penawaran pw ON pw.id_penawaran = pi.id_penawaran
JOIN v_penawaran_harga v ON v.id_penawaran = pi.id_penawaran
LEFT JOIN (SELECT id_promo, id_penawaran, SUM(qty) AS terklaim FROM baris_pesanan
                      WHERE id_promo IS NOT NULL AND status NOT IN ('DIBATALKAN','DIREFUND')
                      GROUP BY id_promo, id_penawaran) k
              ON k.id_promo = pi.id_promo AND k.id_penawaran = pi.id_penawaran;

-- ---------- Pesanan & pembayaran ----------
CREATE OR REPLACE FUNCTION fn_urutan_status(p_status TEXT) RETURNS INT LANGUAGE sql IMMUTABLE AS $$
    SELECT array_position(ARRAY['MENUNGGU_KONFIRMASI','MENUNGGU_PEMBAYARAN','SIAP_CHECKOUT','SUDAH_CHECKOUT',
        'DI_GUDANG_CHINA','DALAM_PENERBANGAN','TIBA_DI_BATAM','BATAM_KE_GUDANG_ID','TIBA_DI_GUDANG_ID',
        'DIKEMAS','DIKIRIM','SELESAI','DIBATALKAN','DIREFUND']::text[], p_status)
$$;

CREATE OR REPLACE VIEW v_pesanan_tagihan WITH (security_invoker = true) AS
WITH b AS (
    SELECT id_pesanan,
                  SUM(qty) FILTER (WHERE status NOT IN ('DIBATALKAN','DIREFUND'))                          AS jumlah_kartu,
                  COALESCE(SUM(qty*harga_satuan) FILTER (WHERE status NOT IN ('DIBATALKAN','DIREFUND')),0) AS subtotal,
                  COALESCE(SUM(qty*harga_satuan) FILTER (WHERE status NOT IN ('DIBATALKAN','DIREFUND') AND wajib_lunas),0) AS subtotal_lunas,
                  COALESCE(SUM(qty*(harga_satuan-modal_satuan)) FILTER (WHERE status NOT IN ('DIBATALKAN','DIREFUND')),0) AS laba_baris,
                  MIN(fn_urutan_status(status)) FILTER (WHERE status NOT IN ('DIBATALKAN','DIREFUND'))         AS urutan_min,
                  COUNT(*) AS n_baris
    FROM baris_pesanan GROUP BY id_pesanan),
pay AS (
    SELECT id_pesanan, SUM(nominal) AS dibayar, MAX(waktu_kirim) AS bayar_terakhir
    FROM pembayaran WHERE status_verifikasi = 'TERVERIFIKASI' GROUP BY id_pesanan),
rf AS (
    SELECT id_pesanan, SUM(nominal) AS direfund FROM refund GROUP BY id_pesanan),
dasar AS (
    SELECT p.id_pesanan, p.kode_pesanan, p.id_client, p.waktu_pesan, p.batas_bayar_dp, p.tiba_gudang_pada,
                  COALESCE(b.jumlah_kartu,0) AS jumlah_kartu, COALESCE(b.subtotal,0) AS subtotal, p.diskon_referral,
                  COALESCE(b.subtotal_lunas,0) AS subtotal_lunas, COALESCE(b.laba_baris,0) AS laba_baris,
                  COALESCE(pay.dibayar,0) - COALESCE(rf.direfund,0) AS dibayar, pay.bayar_terakhir, b.urutan_min,
                  COALESCE(b.n_baris,0) AS n_baris,
                  p.tiba_gudang_pada + fn_param('BATAS_LUNAS_HARI')::int AS batas_pelunasan
    FROM pesanan p LEFT JOIN b USING (id_pesanan) LEFT JOIN pay USING (id_pesanan) LEFT JOIN rf USING (id_pesanan)),
denda AS (
    SELECT d.*,
        CASE WHEN d.tiba_gudang_pada IS NULL THEN 0 ELSE
            greatest(0, (CASE WHEN d.dibayar >= d.subtotal - d.diskon_referral THEN d.bayar_terakhir::date ELSE CURRENT_DATE END)
                                    - d.batas_pelunasan) * fn_param('DENDA_PER_HARI') END AS denda
    FROM dasar d)
SELECT x.*, x.subtotal - x.diskon_referral + x.denda AS total_tagihan,
              CASE WHEN x.subtotal = 0 THEN 0 ELSE
                  least(x.subtotal - x.diskon_referral,
                              round((x.subtotal - x.diskon_referral) / x.subtotal
                                          * ((x.subtotal - x.subtotal_lunas) * fn_param('DP_PERSEN')/100 + x.subtotal_lunas))) END AS dp_minimum,
              x.subtotal - x.diskon_referral + x.denda - x.dibayar AS sisa_tagihan,
              CASE WHEN x.n_baris > 0 AND x.urutan_min IS NULL THEN (CASE WHEN x.dibayar > 0 THEN 'PERLU_REFUND' ELSE 'DIBATALKAN' END)
                        WHEN x.dibayar <= 0 THEN 'BELUM_BAYAR'
                        WHEN x.subtotal - x.diskon_referral + x.denda - x.dibayar <= 0 THEN 'LUNAS'
                        WHEN x.dibayar >= least(x.subtotal - x.diskon_referral, round((x.subtotal - x.diskon_referral) / NULLIF(x.subtotal,0)
                                          * ((x.subtotal - x.subtotal_lunas) * fn_param('DP_PERSEN')/100 + x.subtotal_lunas))) THEN 'DP_MASUK'
                        ELSE 'DP_KURANG' END AS status_bayar,
              CASE WHEN x.urutan_min IS NULL THEN (CASE WHEN x.n_baris = 0 THEN 'BELUM_ADA_ITEM' ELSE 'DIBATALKAN' END)
                        ELSE (ARRAY['MENUNGGU_KONFIRMASI','MENUNGGU_PEMBAYARAN','SIAP_CHECKOUT','SUDAH_CHECKOUT','DI_GUDANG_CHINA',
                                                'DALAM_PENERBANGAN','TIBA_DI_BATAM','BATAM_KE_GUDANG_ID','TIBA_DI_GUDANG_ID','DIKEMAS','DIKIRIM','SELESAI'])[x.urutan_min]
              END AS progres_pesanan,
              x.laba_baris - x.diskon_referral + x.denda AS laba_estimasi
FROM denda x;

-- ---------- Batch, shipper, laporan ----------
CREATE OR REPLACE VIEW v_batch_progres WITH (security_invoker = true) AS
SELECT bt.id_batch, bt.kode_batch, sh.nama_shipper, bt.status,
              COALESCE(SUM(bp.qty * pr.isi_set) FILTER (WHERE bp.status NOT IN ('DIBATALKAN','DIREFUND')), 0) AS jumlah_kartu,
              COALESCE(SUM(bp.qty * pr.isi_set) FILTER (WHERE bp.status NOT IN ('DIBATALKAN','DIREFUND')), 0) * fn_param('BERAT_KARTU_KG') AS berat_estimasi_kg,
              fn_param('MIN_BERAT_BATCH_KG') AS min_berat_kg,
              COALESCE(SUM(bp.qty * bp.modal_satuan) FILTER (WHERE bp.status NOT IN ('DIBATALKAN','DIREFUND')), 0) AS modal_estimasi,
              bt.berat_aktual_kg, fn_ongkir_dari_berat(bt.id_shipper, bt.berat_aktual_kg) AS cek_ongkir_dari_berat,
              bt.ongkir_china_batam, bt.biaya_batam_ke_gudang
FROM batch bt
JOIN shipper sh ON sh.id_shipper = bt.id_shipper
LEFT JOIN baris_pesanan bp ON bp.id_batch = bt.id_batch
LEFT JOIN penawaran pw ON pw.id_penawaran = bp.id_penawaran
LEFT JOIN produk pr ON pr.id_produk = pw.id_produk
GROUP BY bt.id_batch, sh.nama_shipper;

-- Kewajiban bayar ke shipper per bulan (MO-38): tagihan barang per checkout + ongkir per batch
CREATE OR REPLACE VIEW v_kewajiban_shipper WITH (security_invoker = true) AS
SELECT sh.nama_shipper, date_trunc('month', x.tanggal)::date AS bulan,
              SUM(x.barang) AS tagihan_barang, SUM(x.ongkir) AS ongkir, SUM(x.barang + x.ongkir) AS total
FROM (
    SELECT id_shipper, tanggal_checkout AS tanggal, COALESCE(tagihan_barang,0) AS barang, 0 AS ongkir FROM checkout_toko
    UNION ALL
    SELECT id_shipper, COALESCE(tanggal_loading, CURRENT_DATE), 0,
                  COALESCE(ongkir_china_batam,0) + COALESCE(biaya_batam_ke_gudang,0) FROM batch
) x JOIN shipper sh ON sh.id_shipper = x.id_shipper
GROUP BY sh.nama_shipper, date_trunc('month', x.tanggal);

CREATE OR REPLACE VIEW v_stok_kemasan WITH (security_invoker = true) AS
SELECT pk.id_pembelian, pk.jenis, pk.tanggal_beli, pk.jumlah,
              pk.jumlah - COUNT(pg.id_pengiriman) AS sisa,
              round(pk.total_biaya::numeric / pk.jumlah) AS biaya_per_unit,
              (pk.jumlah - COUNT(pg.id_pengiriman)) * round(pk.total_biaya::numeric / pk.jumlah) AS nilai_sisa
FROM pembelian_kemasan pk LEFT JOIN pengiriman pg ON pg.id_pembelian = pk.id_pembelian
GROUP BY pk.id_pembelian;

-- Status kode referral (BR-48)
CREATE OR REPLACE VIEW v_kode_referral_status WITH (security_invoker = true) AS
SELECT kr.id_kode, kr.kode, c.username_tiktok AS pemilik,
              pk.kode_pesanan AS dipakai_di, cp.username_tiktok AS dipakai_oleh,
              CASE WHEN NOT kr.aktif OR c.status = 'BLACKLIST' THEN 'DIBLOKIR'
                        WHEN pk.id_pesanan IS NOT NULL THEN 'SUDAH_DIPAKAI'
                        WHEN EXISTS (SELECT 1 FROM pesanan p2 WHERE p2.id_client = kr.id_client AND p2.id_kode_referral IS NOT NULL) THEN 'HANGUS'
                        ELSE 'AKTIF' END AS status_kode
FROM kode_referral kr
JOIN client c ON c.id_client = kr.id_client
LEFT JOIN pesanan pk ON pk.id_kode_referral = kr.id_kode
LEFT JOIN client cp ON cp.id_client = pk.id_client;

CREATE OR REPLACE VIEW v_rekap_client WITH (security_invoker = true) AS
SELECT c.id_client, c.username_tiktok, c.status,
              COUNT(t.id_pesanan) FILTER (WHERE t.progres_pesanan <> 'DIBATALKAN') AS jumlah_pesanan,
              COALESCE(SUM(t.total_tagihan) FILTER (WHERE t.progres_pesanan <> 'DIBATALKAN'),0) AS total_belanja,
              COALESCE(SUM(t.dibayar),0) AS sudah_dibayar,
              COALESCE(SUM(t.sisa_tagihan) FILTER (WHERE t.progres_pesanan <> 'DIBATALKAN'),0) AS sisa_tagihan,
              MAX(t.waktu_pesan) AS pesanan_terakhir
FROM client c LEFT JOIN v_pesanan_tagihan t ON t.id_client = c.id_client
GROUP BY c.id_client;

-- Laba bersih bulanan (MO-42, BR-51..53)
CREATE OR REPLACE VIEW v_laba_bulanan WITH (security_invoker = true) AS
WITH lp AS (SELECT date_trunc('month', waktu_pesan)::date AS bulan, SUM(laba_estimasi) AS laba_pesanan, SUM(total_tagihan) AS omzet
                        FROM v_pesanan_tagihan WHERE progres_pesanan <> 'DIBATALKAN' GROUP BY 1),
          km AS (SELECT date_trunc('month', dikemas_pada)::date AS bulan, SUM(biaya_kemasan) AS kemasan
                        FROM pengiriman WHERE dikemas_pada IS NOT NULL GROUP BY 1),
          bo AS (SELECT date_trunc('month', tanggal)::date AS bulan, SUM(nominal) AS operasional FROM biaya_operasional GROUP BY 1)
SELECT b.bulan, COALESCE(lp.omzet,0) AS omzet, COALESCE(lp.laba_pesanan,0) AS laba_kotor,
              COALESCE(km.kemasan,0) AS biaya_kemasan, COALESCE(bo.operasional,0) AS biaya_operasional,
              COALESCE(lp.laba_pesanan,0) - COALESCE(km.kemasan,0) - COALESCE(bo.operasional,0) AS laba_bersih
FROM (SELECT bulan FROM lp UNION SELECT bulan FROM km UNION SELECT bulan FROM bo ) b
LEFT JOIN lp USING (bulan) LEFT JOIN km USING (bulan) LEFT JOIN bo USING (bulan);

CREATE OR REPLACE VIEW v_dashboard WITH (security_invoker = true) AS
SELECT COUNT(*) AS total_pesanan,
              COUNT(*) FILTER (WHERE progres_pesanan NOT IN ('SELESAI','DIBATALKAN')) AS pesanan_berjalan,
              COALESCE(SUM(total_tagihan) FILTER (WHERE progres_pesanan <> 'DIBATALKAN'),0) AS omzet,
              COALESCE(SUM(dibayar),0) AS dana_masuk,
              COALESCE(SUM(sisa_tagihan) FILTER (WHERE progres_pesanan <> 'DIBATALKAN'),0) AS sisa_tagihan,
              COALESCE(SUM(laba_estimasi) FILTER (WHERE progres_pesanan <> 'DIBATALKAN'),0) AS profit_estimasi,
              (SELECT COUNT(*) FROM pembayaran WHERE status_verifikasi = 'MENUNGGU') AS pembayaran_belum_dicek,
              (SELECT COALESCE(SUM(qty),0) FROM baris_pesanan WHERE status = 'SIAP_CHECKOUT') AS kartu_siap_checkout
FROM v_pesanan_tagihan;

COMMIT;
