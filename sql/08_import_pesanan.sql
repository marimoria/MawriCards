-- 08_import_pesanan.sql
-- Impor data operasional dari dashboard Google Sheets (4 Des 2026): client, akun Shopee, kode referral,
-- pesanan, item, pembayaran, dan promo "Limited Discount".
-- Di Supabase skrip ini dijalankan sebagai migrasi impor_pesanan_dashboard dengan data asli.
-- Versi di repo publik ini MENYAMARKAN data pribadi client (nama, nomor WhatsApp, email, username,
-- akun Shopee, nama pengirim, tautan bukti bayar). Struktur, kode pesanan, harga, dan status sama persis.
-- Jalankan setelah 07_import_katalog.sql (kode produk MC-xxxx harus sudah ada).

-- Trigger dimatikan sementara supaya waktu/status historis tersimpan apa adanya.
ALTER TABLE pesanan DISABLE TRIGGER USER;
ALTER TABLE baris_pesanan DISABLE TRIGGER USER;
ALTER TABLE pembayaran DISABLE TRIGGER USER;

INSERT INTO client (username_tiktok, nama_penerima, no_whatsapp, email, dibuat_pada) VALUES
 ('mawricards',    'MawriCards',   '080000000000', NULL,                     '2026-11-27 00:00+07'),
 ('pelanggan_01',  'Pelanggan 1',  '080000000001', 'pelanggan01@contoh.id', '2026-11-28 07:52:58+07'),
 ('pelanggan_02',  'Pelanggan 2',  '080000000002', 'pelanggan02@contoh.id', '2026-11-28 08:59:58+07');

INSERT INTO akun_shopee (username_shopee, id_client)
SELECT x.u, c.id_client FROM (VALUES ('shopee_01a','pelanggan_01'), ('shopee_01b','pelanggan_01'),
  ('shopee_02','pelanggan_02')) x(u,c) JOIN client c ON c.username_tiktok = x.c;

INSERT INTO kode_referral (kode, id_client, dibuat_pada, aktif)
SELECT 'PG2CVJ', id_client, '2026-11-27', true FROM client WHERE username_tiktok = 'mawricards';

INSERT INTO pesanan (kode_pesanan, id_client, waktu_pesan, sumber, username_shopee, dikonfirmasi_pada, batas_bayar_dp, catatan)
SELECT x.k, c.id_client, x.w::timestamptz, 'FORM', x.s, x.kf::timestamptz, x.b::timestamptz, x.cat
FROM (VALUES
 ('MWR-261128-001','pelanggan_01','2026-11-28 07:52:58+07','shopee_01a','2026-11-28 08:28+07','2026-11-29 08:28+07',NULL),
 ('MWR-261128-002','pelanggan_02','2026-11-28 08:59:58+07','shopee_02','2026-11-28 10:46+07','2026-11-29 10:46+07','[Lewat batas bayar DP]')
) x(k,u,w,s,kf,b,cat) JOIN client c ON c.username_tiktok = x.u;

INSERT INTO baris_pesanan (id_pesanan, no_baris, id_penawaran, qty, harga_satuan, modal_satuan, wajib_lunas, status, diperbarui_pada)
SELECT p.id_pesanan, x.n, pw.id_penawaran, 1, x.h, x.m, false, 'SIAP_CHECKOUT', x.t::timestamptz
FROM (VALUES
 ('MWR-261128-001',1,'MC-0127', 27000, 13029,'2026-11-28 08:56+07'),
 ('MWR-261128-001',2,'MC-2691',180000,109549,'2026-11-28 08:56+07'),
 ('MWR-261128-002',1,'MC-0079', 39000, 19035,'2026-11-29 11:18+07')
) x(k,n,kode,h,m,t) JOIN pesanan p ON p.kode_pesanan = x.k JOIN penawaran pw ON pw.kode_produk = x.kode;

INSERT INTO pembayaran (kode_pembayaran, id_pesanan, jenis, nominal, metode, nama_pengirim, url_bukti, waktu_kirim,
                        status_verifikasi, diverifikasi_pada)
SELECT x.k, p.id_pesanan, x.j, x.n, x.m, x.nm, x.u, x.w::timestamptz, 'TERVERIFIKASI', x.w::timestamptz
FROM (VALUES
 ('PAY-0001','MWR-261128-001','DP',103500,'QRIS','Pengirim 1','bukti-bayar/contoh/PAY-0001.jpg','2026-11-28 08:52:41+07'),
 ('PAY-0002','MWR-261128-002','PELUNASAN',39000,'BCA','Pengirim 2','bukti-bayar/contoh/PAY-0002.jpg','2026-11-28 17:53:53+07')
) x(k,o,j,n,m,nm,u,w) JOIN pesanan p ON p.kode_pesanan = x.o;

ALTER TABLE pesanan ENABLE TRIGGER USER;
ALTER TABLE baris_pesanan ENABLE TRIGGER USER;
ALTER TABLE pembayaran ENABLE TRIGGER USER;

-- Promo "Limited Discount" (tab Promo Klaim)
INSERT INTO promo (nama_promo, mulai, selesai, persen_diskon, kuota_default)
VALUES ('Limited Discount', '2026-11-30 19:00+07', '2026-12-03 23:59+07', 10, 3);
INSERT INTO promo_item (id_promo, id_penawaran, boleh_dp, aktif)
SELECT pr.id_promo, pw.id_penawaran, x.dp, true
FROM (VALUES ('MC-0183',true),('MC-0190',true),('MC-2602',true),('MC-2433',false),('MC-0192',false),('MC-2597',false),
  ('MC-2589',false),('MC-2586',false),('MC-0272',false),('MC-1650',false),('MC-1652',false),('MC-1656',false),
  ('MC-1695',false),('MC-1703',false)) x(k,dp)
JOIN penawaran pw ON pw.kode_produk = x.k CROSS JOIN promo pr WHERE pr.nama_promo = 'Limited Discount';
