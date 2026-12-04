-- 11_MO_queries.sql  —  satu query per Management Objective (MO-01..MO-42) pada skema revisi
-- Nilai contoh (kode pesanan, username, bulan) bisa diganti sesuai kebutuhan.

-- MO-01

SELECT id_staf, nama_staf, email, peran, aktif, auth_user_id IS NOT NULL AS punya_login
    FROM staf
    ORDER BY peran, nama_staf;

-- MO-02

SELECT r.kode_rarity, r.wajib_lunas, COUNT(p.id_produk) AS jumlah_produk
    FROM rarity r
    LEFT JOIN produk p ON p.id_rarity = r.id_rarity
    GROUP BY r.kode_rarity, r.wajib_lunas
    ORDER BY jumlah_produk DESC, r.kode_rarity;

SELECT s.lini, s.nomor, COUNT(p.id_produk) AS jumlah_produk
    FROM seri s
    LEFT JOIN produk p ON p.id_seri = s.id_seri
    GROUP BY s.lini, s.nomor
    ORDER BY s.lini, s.nomor;

SELECT k.nama_karakter, COUNT(pk.id_produk) AS jumlah_produk
    FROM karakter k
    LEFT JOIN produk_karakter pk ON pk.id_karakter = k.id_karakter
    GROUP BY k.nama_karakter
    ORDER BY jumlah_produk DESC, k.nama_karakter;

-- MO-03

SELECT p.id_produk, p.nama_produk, p.tipe, p.isi_set, p.varian, p.no_kartu, r.kode_rarity,
       s.lini || COALESCE(' ' || s.nomor, '') AS seri,
       string_agg(k.nama_karakter, ', ' ORDER BY k.nama_karakter) AS karakter
    FROM produk p
    JOIN rarity r ON r.id_rarity = p.id_rarity
    JOIN seri s ON s.id_seri = p.id_seri
    LEFT JOIN produk_karakter pk ON pk.id_produk = p.id_produk
    LEFT JOIN karakter k ON k.id_karakter = pk.id_karakter
    GROUP BY p.id_produk, r.kode_rarity, s.lini, s.nomor
    ORDER BY p.id_produk;

-- MO-04

SELECT t.id_toko, t.nama_toko, t.platform, t.tautan_toko, COUNT(pw.id_penawaran) AS jumlah_listing
    FROM toko t
    LEFT JOIN penawaran pw ON pw.id_toko = t.id_toko
    GROUP BY t.id_toko
    ORDER BY jumlah_listing DESC;

-- MO-05

SELECT kode_produk, nama_produk, nama_toko, nama_shipper, harga_rmb, modal_estimasi, harga_saran, harga_jual,
       sisa_stok, status_akhir, tampil_publik
    FROM v_penawaran_harga
    ORDER BY kode_produk;

-- MO-06

SELECT sh.nama_shipper, sh.jalur, sh.aktif, ts.komponen, ts.nilai, ts.keterangan, ts.berlaku_mulai
    FROM shipper sh
    JOIN tarif_shipper ts ON ts.id_shipper = sh.id_shipper
    ORDER BY sh.nama_shipper, ts.komponen, ts.berlaku_mulai DESC;

-- MO-07

SELECT DISTINCT ON (nama_parameter) nama_parameter, nilai, berlaku_mulai
    FROM parameter
    WHERE berlaku_mulai <= now()
    ORDER BY nama_parameter, berlaku_mulai DESC;

SELECT min_total_rmb, persen_fee, berlaku_mulai
    FROM tingkat_fee_custom
    ORDER BY berlaku_mulai DESC, min_total_rmb;

-- MO-08

SELECT hp.tipe, r.kode_rarity, hp.varian, COALESCE(s.lini || ' ' || s.nomor, '(semua seri)') AS seri,
       hp.harga_lama, hp.profit_lama
    FROM harga_pasar hp
    JOIN rarity r ON r.id_rarity = hp.id_rarity
    LEFT JOIN seri s ON s.id_seri = hp.id_seri
    ORDER BY hp.tipe, r.kode_rarity, hp.varian, s.lini, s.nomor;

-- MO-09

SELECT c.id_client, c.username_tiktok, c.nama_penerima, c.no_whatsapp, c.email, c.status, c.alasan_blacklist,
       string_agg(a.username_shopee, ', ') AS akun_shopee
    FROM client c
    LEFT JOIN akun_shopee a ON a.id_client = c.id_client
    GROUP BY c.id_client
    ORDER BY c.dibuat_pada;

-- MO-10

SELECT e.nama_event, e.mulai, e.selesai, e.persen_diskon, e.maks_potongan, e.min_belanja, e.masa_voucher_hari
    FROM event_referral e
    ORDER BY e.mulai DESC;

SELECT kr.kode, c.username_tiktok AS pemilik, kr.aktif, v.status AS status_voucher, v.berlaku_sampai
    FROM kode_referral kr
    JOIN client c ON c.id_client = kr.id_client
    LEFT JOIN voucher_referral v ON v.id_kode = kr.id_kode
    ORDER BY kr.dibuat_pada DESC;

-- MO-11

SELECT pr.nama_promo, pr.mulai, pr.selesai, pr.persen_diskon, pi.id_penawaran, pw.kode_produk,
       pi.harga_promo_manual, COALESCE(pi.kuota, pr.kuota_default) AS kuota, pi.slot_stok, pi.boleh_dp, pi.aktif
    FROM promo pr
    JOIN promo_item pi ON pi.id_promo = pr.id_promo
    JOIN penawaran pw ON pw.id_penawaran = pi.id_penawaran
    ORDER BY pr.mulai DESC, pw.kode_produk;

-- MO-12

SELECT p.kode_pesanan, c.username_tiktok, p.sumber, b.no_baris,
       COALESCE(pw.kode_produk, 'CUSTOM') AS item, b.qty, b.harga_satuan, b.status
    FROM pesanan p
    JOIN client c ON c.id_client = p.id_client
    JOIN baris_pesanan b ON b.id_pesanan = p.id_pesanan
    LEFT JOIN penawaran pw ON pw.id_penawaran = b.id_penawaran
    ORDER BY p.waktu_pesan DESC, b.no_baris;

-- MO-13

SELECT pb.kode_pembayaran, p.kode_pesanan, pb.jenis, pb.nominal, pb.metode, pb.url_bukti,
       pb.status_verifikasi, pb.diverifikasi_pada
    FROM pembayaran pb
    JOIN pesanan p ON p.id_pesanan = pb.id_pesanan
    ORDER BY pb.waktu_kirim DESC;

-- MO-14

SELECT ct.id_checkout, sh.nama_shipper, ct.tanggal_checkout, ct.no_order_shipper, ct.tagihan_barang,
       COUNT(b.no_baris) AS jumlah_baris
    FROM checkout_toko ct
    JOIN shipper sh ON sh.id_shipper = ct.id_shipper
    LEFT JOIN baris_pesanan b ON b.id_checkout = ct.id_checkout
    GROUP BY ct.id_checkout, sh.nama_shipper
    ORDER BY ct.tanggal_checkout DESC;

SELECT kode_batch, nama_shipper, status, jumlah_kartu, berat_estimasi_kg, berat_aktual_kg
    FROM v_batch_progres
    ORDER BY kode_batch;

-- MO-15

SELECT pg.id_pengiriman, c.username_tiktok, pg.status, pg.link_shopee, pg.jenis_kemasan, pg.kurir, pg.resi,
       string_agg(p.kode_pesanan, ', ') AS pesanan
    FROM pengiriman pg
    JOIN client c ON c.id_client = pg.id_client
    LEFT JOIN pesanan p ON p.id_pengiriman = pg.id_pengiriman
    GROUP BY pg.id_pengiriman, c.username_tiktok
    ORDER BY pg.id_pengiriman DESC;

SELECT id_pembelian, tanggal_beli, sumber, jenis, jumlah, total_biaya
    FROM pembelian_kemasan
    ORDER BY tanggal_beli DESC;

-- MO-16

SELECT r.id_refund, p.kode_pesanan, r.no_baris, r.alasan, r.nominal, r.metode, r.diterima_dari_shipper, r.waktu_refund
    FROM refund r
    JOIN pesanan p ON p.id_pesanan = r.id_pesanan
    ORDER BY r.waktu_refund DESC;

SELECT tanggal, kategori, nominal, keterangan
    FROM biaya_operasional
    ORDER BY tanggal DESC;

-- MO-17

SELECT kode_produk, nama_produk, kode_rarity, lini, nomor_seri, karakter, harga_jual, sisa_stok
    FROM v_katalog_publik
    WHERE nama_produk ILIKE '%applejack%'
      AND kode_rarity = 'SSR'
      AND lini = 'Moon'
    ORDER BY harga_jual;

-- MO-18

SELECT no_kartu, kode_produk, nama_toko, platform, nama_shipper, harga_rmb, harga_jual, sisa_stok, status_akhir
    FROM v_penawaran_harga
    WHERE no_kartu IN (SELECT no_kartu FROM v_penawaran_harga WHERE no_kartu IS NOT NULL
                       GROUP BY no_kartu HAVING COUNT(DISTINCT nama_toko) > 1)
    ORDER BY no_kartu, harga_jual;

-- MO-19

SELECT p.kode_pesanan, c.username_tiktok, c.no_whatsapp, t.total_tagihan, t.status_bayar, t.progres_pesanan
    FROM pesanan p
    JOIN client c ON c.id_client = p.id_client
    JOIN v_pesanan_tagihan t ON t.id_pesanan = p.id_pesanan
    WHERE p.kode_pesanan = 'MWR-261128-001'
       OR c.username_tiktok = 'dummy_tester'
       OR c.no_whatsapp LIKE '%0001';

-- MO-20

SELECT pb.kode_pembayaran, p.kode_pesanan, c.username_tiktok, pb.jenis, pb.nominal, pb.metode,
       pb.nama_pengirim, pb.url_bukti, pb.waktu_kirim
    FROM pembayaran pb
    JOIN pesanan p ON p.id_pesanan = pb.id_pesanan
    JOIN client c ON c.id_client = p.id_client
    WHERE pb.status_verifikasi = 'MENUNGGU'
    ORDER BY pb.waktu_kirim;

-- MO-21

SELECT s.kode, s.pemilik, s.status_kode, s.dipakai_di, s.dipakai_oleh, v.status AS status_voucher, v.berlaku_sampai
    FROM v_kode_referral_status s
    LEFT JOIN voucher_referral v ON v.id_kode = s.id_kode
    WHERE s.pemilik = 'mawricards';

-- MO-22

SELECT 'WHATSAPP' AS dasar, c.no_whatsapp AS nilai, string_agg(c.username_tiktok, ', ') AS akun
    FROM client c
    GROUP BY c.no_whatsapp
    HAVING COUNT(*) > 1
UNION ALL
SELECT 'SHOPEE', p.username_shopee, string_agg(DISTINCT c.username_tiktok, ', ')
    FROM pesanan p
    JOIN client c ON c.id_client = p.id_client
    WHERE p.username_shopee IS NOT NULL
    GROUP BY p.username_shopee
    HAVING COUNT(DISTINCT p.id_client) > 1;

-- MO-23

SELECT p.kode_pesanan, b.no_baris, b.status, b.diperbarui_pada
    FROM baris_pesanan b
    JOIN pesanan p ON p.id_pesanan = b.id_pesanan
    ORDER BY fn_urutan_status(b.status), p.kode_pesanan, b.no_baris;

SELECT p.kode_pesanan, rb.no_baris, rb.status_lama, rb.status_baru, rb.waktu,
       COALESCE(s.nama_staf, 'Sistem') AS pelaku
    FROM riwayat_baris rb
    JOIN pesanan p ON p.id_pesanan = rb.id_pesanan
    LEFT JOIN staf s ON s.id_staf = rb.id_staf
    ORDER BY rb.waktu DESC;

-- MO-24

SELECT t.kode_pesanan, t.batas_bayar_dp, t.dibayar, t.dp_minimum, t.status_bayar,
       CASE WHEN t.batas_bayar_dp < now() AND t.dibayar < t.dp_minimum THEN 'LEWAT BATAS' ELSE 'MASIH BERLAKU' END AS keadaan
    FROM v_pesanan_tagihan t
    WHERE t.batas_bayar_dp IS NOT NULL
    ORDER BY t.batas_bayar_dp;

-- MO-25

SELECT kode_pesanan, total_tagihan, dibayar, sisa_tagihan, status_bayar
    FROM v_pesanan_tagihan
    ORDER BY status_bayar, kode_pesanan;

-- MO-26

SELECT kode_pesanan, tiba_gudang_pada, batas_pelunasan, sisa_tagihan, denda
    FROM v_pesanan_tagihan
    WHERE batas_pelunasan IS NOT NULL
    ORDER BY batas_pelunasan;

-- MO-27

SELECT nama_promo, kode_produk, harga_promo, kuota, terklaim, sisa, boleh_dp, berjalan
    FROM v_promo_sisa
    ORDER BY nama_promo, sisa;

-- MO-28

SELECT sh.nama_shipper, t.nama_toko, COUNT(*) AS jumlah_baris, SUM(b.qty) AS jumlah_kartu,
       SUM(b.modal_satuan * b.qty) AS modal
    FROM baris_pesanan b
    JOIN penawaran pw ON pw.id_penawaran = b.id_penawaran
    JOIN shipper sh ON sh.id_shipper = pw.id_shipper
    JOIN toko t ON t.id_toko = pw.id_toko
    WHERE b.status = 'SIAP_CHECKOUT'
    GROUP BY sh.nama_shipper, t.nama_toko
    ORDER BY sh.nama_shipper, jumlah_kartu DESC;

-- MO-29

SELECT kode_batch, nama_shipper, status, berat_estimasi_kg, min_berat_kg,
       GREATEST(min_berat_kg - berat_estimasi_kg, 0) AS kurang_kg
    FROM v_batch_progres
    ORDER BY kode_batch;

-- MO-30

SELECT p.kode_pesanan, b.no_baris, pw.kode_produk, b.kondisi, b.url_foto_kondisi
    FROM baris_pesanan b
    JOIN pesanan p ON p.id_pesanan = b.id_pesanan
    LEFT JOIN penawaran pw ON pw.id_penawaran = b.id_penawaran
    WHERE b.kondisi <> 'BELUM_DICEK'
    ORDER BY b.kondisi, p.kode_pesanan;

-- MO-31

SELECT pg.id_pengiriman, c.username_tiktok, pg.status, pg.kurir, pg.resi, pg.dikemas_pada, pg.dikirim_pada, pg.diterima_pada
    FROM pengiriman pg
    JOIN client c ON c.id_client = pg.id_client
    WHERE pg.status <> 'DITERIMA'
    ORDER BY pg.id_pengiriman;

-- MO-32

SELECT jenis, SUM(sisa) AS sisa, SUM(nilai_sisa) AS nilai_sisa
    FROM v_stok_kemasan
    GROUP BY jenis;

-- MO-33

SELECT p.kode_pesanan, r.no_baris, r.alasan, r.nominal AS refund_ke_client, r.diterima_dari_shipper,
       r.nominal - COALESCE(r.diterima_dari_shipper, 0) AS selisih
    FROM refund r
    JOIN pesanan p ON p.id_pesanan = r.id_pesanan
    ORDER BY r.waktu_refund DESC;

-- MO-34

SELECT la.waktu, la.nama_tabel, la.aksi, la.kunci, COALESCE(s.nama_staf, 'Sistem') AS pelaku, la.data_lama, la.data_baru
    FROM log_audit la
    LEFT JOIN staf s ON s.id_staf = la.id_staf
    ORDER BY la.waktu DESC
    LIMIT 100;

-- MO-35

SELECT * FROM v_dashboard;

-- MO-36

SELECT kode_pesanan, subtotal, diskon_referral, denda, total_tagihan, dp_minimum, dibayar, sisa_tagihan
    FROM v_pesanan_tagihan
    WHERE kode_pesanan = 'MWR-261128-001';

-- MO-37

SELECT username_tiktok, status, jumlah_pesanan, total_belanja, sudah_dibayar, sisa_tagihan
    FROM v_rekap_client
    ORDER BY total_belanja DESC;

-- MO-38

SELECT nama_shipper, bulan, tagihan_barang, ongkir, total
    FROM v_kewajiban_shipper
    ORDER BY bulan DESC, nama_shipper;

-- MO-39

SELECT kode_batch, nama_shipper, status, jumlah_kartu, berat_estimasi_kg, modal_estimasi,
       cek_ongkir_dari_berat, ongkir_china_batam, biaya_batam_ke_gudang
    FROM v_batch_progres
    ORDER BY kode_batch;

-- MO-40

SELECT r.username_tiktok, r.jumlah_pesanan, r.total_belanja, r.pesanan_terakhir,
       string_agg(t.kode_pesanan || ' (' || t.total_tagihan || ')', ', ' ORDER BY t.waktu_pesan) AS riwayat
    FROM v_rekap_client r
    JOIN v_pesanan_tagihan t ON t.id_client = r.id_client
    GROUP BY r.id_client, r.username_tiktok, r.jumlah_pesanan, r.total_belanja, r.pesanan_terakhir
    ORDER BY r.total_belanja DESC
    LIMIT 10;

-- MO-41

SELECT s.kode, s.pemilik, s.status_kode, s.dipakai_di, s.dipakai_oleh,
       v.status AS status_voucher, pv.kode_pesanan AS voucher_dipakai_di
    FROM v_kode_referral_status s
    LEFT JOIN voucher_referral v ON v.id_kode = s.id_kode
    LEFT JOIN pesanan pv ON pv.id_voucher = v.id_voucher
    ORDER BY s.kode;

-- MO-42

SELECT bulan, omzet, laba_kotor, biaya_kemasan, biaya_operasional, laba_bersih
    FROM v_laba_bulanan
    ORDER BY bulan DESC;
