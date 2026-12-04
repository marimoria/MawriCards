-- 06_seed.sql  —  data acuan dari dashboard produksi (tab Pengaturan, Lists, Harga Lama; 4 Des 2026)
-- Data client dan pesanan asli TIDAK ditaruh di sini; dimuat lewat impor CSV (panduan langkah 6).
BEGIN;

INSERT INTO rarity (kode_rarity, wajib_lunas)
SELECT r, r IN ('SC','SP','SE') FROM unnest(ARRAY['-','ACR','AR','BP','C','CH','CR','FR','GR','HR','ID','LSR','MT','MTR',
  'N','OR','PR','R','RR','SC','SCR','SE','SGR','SP','SPR','SR','SSR','SSR/SR','TGR','TR','UGR','UR','USR','XR','ZR']) r;

INSERT INTO seri (lini, nomor)
SELECT 'Moon', g FROM generate_series(1,13) g UNION ALL
SELECT 'Fun', g FROM generate_series(1,9) g UNION ALL
SELECT 'Star', g FROM generate_series(1,3) g UNION ALL
SELECT 'Rainbow', g FROM generate_series(1,5) g UNION ALL
SELECT 'Lunar', g FROM generate_series(1,2) g UNION ALL
SELECT 'TCG BP', g FROM generate_series(1,5) g UNION ALL
SELECT 'Advent', g FROM generate_series(1,2) g UNION ALL
SELECT 'Misc', NULL UNION ALL SELECT 'Lainnya', NULL;

INSERT INTO karakter (nama_karakter) VALUES
 ('Twilight Sparkle'),('Applejack'),('Fluttershy'),('Pinkie Pie'),('Rarity'),('Rainbow Dash'),('Spike'),
 ('Princess Celestia'),('Princess Luna'),('Princess Cadance'),('Discord'),('Big McIntosh'),('Apple Bloom'),
 ('Sweetie Belle'),('Scootaloo'),('Starlight Glimmer'),('Sunset Shimmer'),('Zephyr Breeze'),('Maud Pie'),('Adagio Dazzle');

INSERT INTO shipper (nama_shipper, jalur) VALUES ('CiG Logistics','UDARA'), ('Celine','UDARA');

-- Rate card CiG (chat CiG 21 Nov 2026, handling per kg sejak 27 Nov 2026) dan Celine (rumus PRICE_CEL)
INSERT INTO tarif_shipper (id_shipper, komponen, nilai, keterangan, berlaku_mulai)
SELECT s.id_shipper, x.k, x.v, x.ket, '2026-11-27'
FROM shipper s JOIN (VALUES
  ('CiG Logistics','FEE_BELANJA_PERSEN',5,'Total belanja + 5% (charge kartu kredit aplikasi China)'),
  ('CiG Logistics','UDARA_PER_KG',150000,'China ke Batam via udara, all in'),
  ('CiG Logistics','HANDLING_PER_KG',15000,'Fee CiG Batam per kg, repack gratis'),
  ('CiG Logistics','LASTMILE_PER_KG',36000,'J&T REG Tanjung Pinang ke Dramaga (ECO 24.500)'),
  ('CiG Logistics','MIN_BERAT_KG',1,'Minimal tagih 1 kg per loading'),
  ('CiG Logistics','KELIPATAN_BERAT_KG',0.5,'Dibulatkan ke atas per 0,5 kg'),
  ('Celine','KURS',3000,'Kurs Celine'),
  ('Celine','FEE_PER_LINK',5000,'Fee per link'),
  ('Celine','BIAYA_PER_KARTU',2256,'188 x 12 per kartu')
) x(nama,k,v,ket) ON x.nama = s.nama_shipper;

INSERT INTO parameter (nama_parameter, nilai, berlaku_mulai) VALUES
 ('KURS_CNY_LIVE', 2765.22, '2026-12-04'), ('KURS_BUFFER', 100, '2026-11-27'), ('KURS_CUSTOM', 2900, '2026-11-27'),
 ('KURS_BAO_LAMA', 2850, '2026-11-27'), ('BERAT_KARTU_KG', 0.02, '2026-11-27'), ('MIN_BERAT_BATCH_KG', 1, '2026-11-27'),
 ('DP_PERSEN', 50, '2026-11-27'), ('BATAS_LUNAS_HARI', 14, '2026-11-27'), ('DENDA_PER_HARI', 20000, '2026-11-27'),
 ('BATAS_BAYAR_DP_JAM', 24, '2026-11-27'), ('MARKUP', 50, '2026-11-27'), ('PROFIT_MIN', 10000, '2026-11-27'),
 ('PROFIT_MAKS_BARU', 100000, '2026-11-27'), ('PEMBULATAN', 1000, '2026-11-27'), ('TALANGAN_MAKS', 15000, '2026-11-27'),
 ('DISKON_LUNAS', 5, '2026-11-27'), ('AUTO_BATAL', 0, '2026-11-27');

INSERT INTO tingkat_fee_custom (min_total_rmb, persen_fee, berlaku_mulai) VALUES
 (0, 20, '2026-11-27'), (100, 15, '2026-11-27'), (500, 10, '2026-11-27');

INSERT INTO event_referral (nama_event, mulai, selesai) VALUES
 ('Event Referral Desember 2026', '2026-11-26 00:00+07', '2026-12-31 23:59+07');

-- Harga pasar lengkap dari tab "Harga Lama" (34 per seri + 16 baris "(semua seri)" dengan id_seri NULL)
INSERT INTO harga_pasar (tipe, id_rarity, varian, id_seri, harga_lama, profit_lama)
SELECT x.t, r.id_rarity, x.v, s.id_seri, x.h, x.p
FROM (VALUES
  ('SATUAN','AR','NORMAL','Advent',1,90000,47250),
  ('SATUAN','AR','NORMAL','Advent',2,90000,59006),
  ('SATUAN','CR','NORMAL','Fun',1,100000,46598),
  ('SATUAN','CR','NORMAL','Fun',2,85000,60490),
  ('SATUAN','CR','NORMAL','Fun',3,85000,49411),
  ('SATUAN','LSR','NORMAL','Moon',12,40000,22936),
  ('SATUAN','OR','NORMAL','Star',1,145000,93344),
  ('SATUAN','SC','NORMAL','Moon',11,585000,63878),
  ('SATUAN','SC','NORMAL','Moon',6,370000,106375),
  ('SATUAN','SGR','NORMAL','Moon',10,90000,63887),
  ('SATUAN','SGR','NORMAL','Moon',11,100000,68365),
  ('SATUAN','SGR','NORMAL','Moon',12,120000,61575),
  ('SATUAN','SGR','NORMAL','Moon',5,100000,57250),
  ('SATUAN','SGR','NORMAL','Moon',8,95000,56525),
  ('SATUAN','SGR','NORMAL','Moon',9,100000,68935),
  ('SATUAN','UR','HIDDEN','Moon',12,100000,68365),
  ('SATUAN','UR','HIDDEN','Moon',9,55000,30953),
  ('SATUAN','UR','NORMAL','Moon',10,38000,18513),
  ('SATUAN','UR','NORMAL','Moon',12,35000,7747),
  ('SATUAN','USR','NORMAL','Advent',1,90000,68625),
  ('SATUAN','XR','NORMAL','Rainbow',3,115000,55506),
  ('SATUAN','ZR','NORMAL','Moon',10,170000,89879),
  ('SATUAN','ZR','NORMAL','Moon',11,180000,126634),
  ('SATUAN','ZR','NORMAL','Moon',12,175000,81662),
  ('SATUAN','ZR','NORMAL','Moon',8,175000,83088),
  ('SATUAN','ZR','NORMAL','Moon',9,160000,53838),
  ('SET','LSR','NORMAL','Moon',12,275000,207740),
  ('SET','SGR','NORMAL','Moon',11,400000,261490),
  ('SET','SGR','NORMAL','Moon',12,550000,300661),
  ('SET','UR','INCLUDES_HIDDEN','Moon',12,250000,178786),
  ('SET','UR','NORMAL','Moon',10,200000,93161),
  ('SET','UR','NORMAL','Moon',12,180000,121575),
  ('SET','ZR','NORMAL','Moon',11,550000,265036),
  ('SET','ZR','NORMAL','Moon',12,600000,331958),
  ('SATUAN','AR','NORMAL',NULL,NULL,90000,54375),
  ('SATUAN','CR','NORMAL',NULL,NULL,85000,60490),
  ('SATUAN','LSR','NORMAL',NULL,NULL,40000,22936),
  ('SATUAN','OR','NORMAL',NULL,NULL,145000,93344),
  ('SATUAN','SC','NORMAL',NULL,NULL,370000,88562),
  ('SATUAN','SGR','NORMAL',NULL,NULL,100000,61575),
  ('SATUAN','UR','HIDDEN',NULL,NULL,77500,49659),
  ('SATUAN','UR','NORMAL',NULL,NULL,36500,13059),
  ('SATUAN','USR','NORMAL',NULL,NULL,90000,68625),
  ('SATUAN','XR','NORMAL',NULL,NULL,115000,55506),
  ('SATUAN','ZR','NORMAL',NULL,NULL,172500,82375),
  ('SET','LSR','NORMAL',NULL,NULL,275000,207740),
  ('SET','SGR','NORMAL',NULL,NULL,500000,300661),
  ('SET','UR','INCLUDES_HIDDEN',NULL,NULL,250000,178786),
  ('SET','UR','NORMAL',NULL,NULL,180000,121575),
  ('SET','ZR','NORMAL',NULL,NULL,600000,324904)
) x(t,r,v,l,n,h,p)
JOIN rarity r ON r.kode_rarity = x.r
LEFT JOIN seri s ON s.lini = x.l AND s.nomor = x.n;

-- Katalog asli (3.104 listing) dimuat lewat 07_import_katalog.sql
COMMIT;
