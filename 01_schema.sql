-- 01_schema.sql  —  MawriCards Jastip, skema revisi (31 tabel)
-- Sistem: jastip selalu buka, checkout Senin/Rabu/Jumat, shipper CiG Logistics (udara) dan Celine,
-- batch pengiriman per minimal 1 kg, pembayaran BCA/QRIS dengan verifikasi bukti, referral dan promo klaim.
-- Semua FK memakai ON DELETE RESTRICT kecuali tertulis CASCADE.
BEGIN;

-- ============ STAF ============
CREATE TABLE staf (
  id_staf        INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  auth_user_id   UUID UNIQUE REFERENCES auth.users(id) ON DELETE SET NULL,
  nama_staf      VARCHAR(100) NOT NULL,
  email          VARCHAR(150) NOT NULL UNIQUE,
  peran          VARCHAR(15)  NOT NULL CHECK (peran IN ('OWNER','CS','PROCUREMENT','PD')),
  aktif          BOOLEAN NOT NULL DEFAULT true
);

-- ============ KATALOG ============
CREATE TABLE rarity (
  id_rarity      INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  kode_rarity    VARCHAR(10) NOT NULL UNIQUE,
  wajib_lunas    BOOLEAN NOT NULL DEFAULT false          -- SC, SP, SE (BR-11)
);

CREATE TABLE seri (
  id_seri        INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  lini           VARCHAR(40) NOT NULL,                   -- Moon, Fun, Advent, ...
  nomor          INT CHECK (nomor > 0),                  -- NULL bila seri tanpa nomor
  UNIQUE NULLS NOT DISTINCT (lini, nomor)
);

CREATE TABLE karakter (
  id_karakter    INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  nama_karakter  VARCHAR(100) NOT NULL UNIQUE
);

CREATE TABLE produk (
  id_produk      INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  nama_produk    VARCHAR(200) NOT NULL,
  tipe           VARCHAR(6)  NOT NULL CHECK (tipe IN ('SATUAN','SET')),
  isi_set        INT NOT NULL DEFAULT 1 CHECK (isi_set >= 1),
  id_rarity      INT NOT NULL REFERENCES rarity(id_rarity),
  id_seri        INT NOT NULL REFERENCES seri(id_seri),
  varian         VARCHAR(30) NOT NULL DEFAULT 'NORMAL' CHECK (varian <> '' AND varian = upper(varian)),  -- NORMAL, HIDDEN, INCLUDES_HIDDEN, CRYSTAL, GOLD, ...
  no_kartu       VARCHAR(30),                            -- nomor cetak kartu (mis. SSR-012), penggabung listing
  CHECK (tipe = 'SET' OR isi_set = 1)
);

CREATE TABLE produk_karakter (
  id_produk      INT NOT NULL REFERENCES produk(id_produk) ON DELETE CASCADE,
  id_karakter    INT NOT NULL REFERENCES karakter(id_karakter),
  PRIMARY KEY (id_produk, id_karakter)
);

CREATE TABLE harga_pasar (                               -- tab "Harga Lama"
  id_harga_pasar INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  tipe           VARCHAR(6) NOT NULL CHECK (tipe IN ('SATUAN','SET')),
  id_rarity      INT NOT NULL REFERENCES rarity(id_rarity),
  varian         VARCHAR(30) NOT NULL DEFAULT 'NORMAL' CHECK (varian <> '' AND varian = upper(varian)),  -- NORMAL, HIDDEN, INCLUDES_HIDDEN, CRYSTAL, GOLD, ...
  id_seri        INT REFERENCES seri(id_seri),           -- NULL = berlaku semua seri
  harga_lama     NUMERIC(12,0) NOT NULL CHECK (harga_lama > 0),
  profit_lama    NUMERIC(12,0) NOT NULL CHECK (profit_lama >= 0),
  UNIQUE NULLS NOT DISTINCT (tipe, id_rarity, varian, id_seri)
);

CREATE TABLE toko (
  id_toko        INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  nama_toko      VARCHAR(150) NOT NULL,
  platform       VARCHAR(15) NOT NULL CHECK (platform IN ('XIANYU','PINDUODUO','TAOBAO','LAINNYA')),
  tautan_toko    TEXT CHECK (tautan_toko ~ '^https?://'),
  UNIQUE (nama_toko, platform)
);

CREATE TABLE shipper (
  id_shipper     INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  nama_shipper   VARCHAR(50) NOT NULL UNIQUE,            -- CiG Logistics, Celine
  jalur          VARCHAR(10) NOT NULL DEFAULT 'UDARA' CHECK (jalur IN ('UDARA','LAUT','LAINNYA')),
  aktif          BOOLEAN NOT NULL DEFAULT true
);

CREATE TABLE penawaran (                                 -- satu listing = satu kode MC
  id_penawaran   INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  kode_produk    VARCHAR(10) NOT NULL UNIQUE CHECK (kode_produk ~ '^MC-[0-9]{4,5}$'),
  id_produk      INT NOT NULL REFERENCES produk(id_produk),
  id_toko        INT NOT NULL REFERENCES toko(id_toko),
  id_shipper     INT NOT NULL REFERENCES shipper(id_shipper),
  tautan         TEXT NOT NULL CHECK (tautan ~ '^https?://'),
  harga_rmb      NUMERIC(10,2) NOT NULL CHECK (harga_rmb > 0),
  harga_final    NUMERIC(12,0) CHECK (harga_final > 0),  -- NULL = pakai harga saran sistem
  status         VARCHAR(10) NOT NULL DEFAULT 'TERSEDIA' CHECK (status IN ('TERSEDIA','SOLD_OUT','ARSIP')),
  tampil_publik  BOOLEAN NOT NULL DEFAULT true,
  stok           INT CHECK (stok >= 0),                  -- NULL = stok tidak dibatasi
  url_gambar     TEXT CHECK (url_gambar ~ '^https?://'),
  disetujui_oleh INT REFERENCES staf(id_staf),
  dibuat_pada    TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ============ TARIF & PARAMETER (berversi) ============
CREATE TABLE tarif_shipper (
  id_tarif       INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  id_shipper     INT NOT NULL REFERENCES shipper(id_shipper),
  komponen       VARCHAR(25) NOT NULL CHECK (komponen IN
                   ('KURS','FEE_BELANJA_PERSEN','UDARA_PER_KG','HANDLING_PER_KG','LASTMILE_PER_KG',
                    'FEE_PER_LINK','BIAYA_PER_KARTU','MIN_BERAT_KG','KELIPATAN_BERAT_KG')),
  nilai          NUMERIC(14,4) NOT NULL CHECK (nilai >= 0),
  keterangan     TEXT,
  berlaku_mulai  TIMESTAMPTZ NOT NULL DEFAULT now(),
  ditetapkan_oleh INT REFERENCES staf(id_staf),
  UNIQUE (id_shipper, komponen, berlaku_mulai)
);

CREATE TABLE parameter (
  id_parameter   INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  nama_parameter VARCHAR(30) NOT NULL CHECK (nama_parameter IN
                   ('KURS_CNY_LIVE','KURS_BUFFER','KURS_CUSTOM','KURS_BAO_LAMA','BERAT_KARTU_KG',
                    'MIN_BERAT_BATCH_KG','DP_PERSEN','BATAS_LUNAS_HARI','DENDA_PER_HARI','BATAS_BAYAR_DP_JAM',
                    'MARKUP','PROFIT_MIN','PROFIT_MAKS_BARU','PEMBULATAN','TALANGAN_MAKS','DISKON_LUNAS',
                    'AUTO_BATAL')),
  nilai          NUMERIC(14,4) NOT NULL,
  berlaku_mulai  TIMESTAMPTZ NOT NULL DEFAULT now(),
  ditetapkan_oleh INT REFERENCES staf(id_staf),
  UNIQUE (nama_parameter, berlaku_mulai)
);

CREATE TABLE tingkat_fee_custom (                        -- fee custom CO 20% / 15% / 10%
  id_tingkat     INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  min_total_rmb  NUMERIC(10,2) NOT NULL CHECK (min_total_rmb >= 0),
  persen_fee     NUMERIC(5,2) NOT NULL CHECK (persen_fee BETWEEN 0 AND 100),
  berlaku_mulai  TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (min_total_rmb, berlaku_mulai)
);

-- ============ CLIENT ============
CREATE TABLE client (
  id_client      INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  auth_user_id   UUID UNIQUE REFERENCES auth.users(id) ON DELETE SET NULL,
  username_tiktok VARCHAR(50) NOT NULL CHECK (username_tiktok !~ '^@' AND username_tiktok <> ''),
  nama_penerima  VARCHAR(100) NOT NULL,
  no_whatsapp    VARCHAR(20) NOT NULL CHECK (no_whatsapp ~ '^08[0-9]{7,13}$'),
  email          VARCHAR(150) CHECK (email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
  status         VARCHAR(10) NOT NULL DEFAULT 'AKTIF' CHECK (status IN ('AKTIF','BLACKLIST')),
  alasan_blacklist TEXT,
  dibuat_pada    TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (status = 'AKTIF' OR alasan_blacklist IS NOT NULL)
);
CREATE UNIQUE INDEX uq_client_username ON client (lower(username_tiktok));

CREATE TABLE akun_shopee (
  username_shopee VARCHAR(60) PRIMARY KEY,               -- unik: satu akun Shopee hanya milik 1 client (deteksi abuse)
  id_client      INT NOT NULL REFERENCES client(id_client) ON DELETE CASCADE
);

-- ============ REFERRAL & PROMO ============
CREATE TABLE event_referral (
  id_event       INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  nama_event     VARCHAR(100) NOT NULL,
  mulai          TIMESTAMPTZ NOT NULL,
  selesai        TIMESTAMPTZ NOT NULL CHECK (selesai > mulai),
  persen_diskon  NUMERIC(5,2) NOT NULL DEFAULT 10 CHECK (persen_diskon BETWEEN 0 AND 100),
  maks_potongan  NUMERIC(12,0) NOT NULL DEFAULT 20000 CHECK (maks_potongan >= 0),
  min_belanja    NUMERIC(12,0) NOT NULL DEFAULT 75000 CHECK (min_belanja >= 0),
  masa_voucher_hari INT NOT NULL DEFAULT 30 CHECK (masa_voucher_hari > 0)
);

CREATE TABLE kode_referral (
  id_kode        INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  kode           VARCHAR(10) NOT NULL UNIQUE CHECK (kode ~ '^[BCDFGHJKMNPQRSTVWXYZ2-9]{5,10}$'),
  id_client      INT NOT NULL UNIQUE REFERENCES client(id_client),   -- 1 client = 1 kode (BR-46)
  dibuat_pada    DATE NOT NULL DEFAULT CURRENT_DATE,
  aktif          BOOLEAN NOT NULL DEFAULT true                        -- false = diblokir owner
);

CREATE TABLE promo (
  id_promo       INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  nama_promo     VARCHAR(100) NOT NULL,
  mulai          TIMESTAMPTZ NOT NULL,
  selesai        TIMESTAMPTZ NOT NULL CHECK (selesai > mulai),
  persen_diskon  NUMERIC(5,2) NOT NULL CHECK (persen_diskon BETWEEN 0 AND 100),
  kuota_default  INT NOT NULL CHECK (kuota_default > 0)
);

CREATE TABLE promo_item (
  id_promo       INT NOT NULL REFERENCES promo(id_promo) ON DELETE CASCADE,
  id_penawaran   INT NOT NULL REFERENCES penawaran(id_penawaran),
  harga_promo_manual NUMERIC(12,0) CHECK (harga_promo_manual > 0),
  kuota          INT CHECK (kuota > 0),                  -- NULL = kuota_default
  slot_stok      INT CHECK (slot_stok >= 0),
  boleh_dp       BOOLEAN NOT NULL DEFAULT false,
  aktif          BOOLEAN NOT NULL DEFAULT true,
  PRIMARY KEY (id_promo, id_penawaran)
);

-- ============ PENGADAAN & PENGIRIMAN ============
CREATE TABLE checkout_toko (                             -- checkout Senin/Rabu/Jumat
  id_checkout    INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  id_shipper     INT NOT NULL REFERENCES shipper(id_shipper),
  tanggal_checkout DATE NOT NULL DEFAULT CURRENT_DATE,
  no_order_shipper VARCHAR(60),                          -- No. Order CiG
  tagihan_barang NUMERIC(12,0) CHECK (tagihan_barang >= 0),  -- tagihan aktual barang (Rp)
  dicatat_oleh   INT REFERENCES staf(id_staf)
);

CREATE TABLE batch (                                     -- satu loading/penerbangan, minimal 1 kg
  id_batch       INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  kode_batch     VARCHAR(20) NOT NULL UNIQUE,
  id_shipper     INT NOT NULL REFERENCES shipper(id_shipper),
  status         VARCHAR(20) NOT NULL DEFAULT 'MENGUMPULKAN' CHECK (status IN
                   ('MENGUMPULKAN','DALAM_PENERBANGAN','TIBA_DI_BATAM','BATAM_KE_GUDANG_ID','TIBA_DI_GUDANG_ID')),
  muat_di_bawah_minimum BOOLEAN NOT NULL DEFAULT false,  -- keputusan owner untuk loading < 1 kg
  tanggal_loading DATE,
  berat_aktual_kg NUMERIC(6,2) CHECK (berat_aktual_kg > 0),
  ongkir_china_batam NUMERIC(12,0) CHECK (ongkir_china_batam >= 0),
  biaya_batam_ke_gudang NUMERIC(12,0) CHECK (biaya_batam_ke_gudang >= 0),
  resi           VARCHAR(60),
  tanggal_tiba   DATE,
  catatan        TEXT,
  CHECK (tanggal_tiba IS NULL OR tanggal_loading IS NULL OR tanggal_tiba >= tanggal_loading)
);

CREATE TABLE pembelian_kemasan (
  id_pembelian   INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  tanggal_beli   DATE NOT NULL DEFAULT CURRENT_DATE,
  sumber         VARCHAR(100) NOT NULL,
  jenis          VARCHAR(10) NOT NULL CHECK (jenis IN ('KECIL','BESAR')),
  jumlah         INT NOT NULL CHECK (jumlah > 0),
  total_biaya    NUMERIC(12,0) NOT NULL CHECK (total_biaya >= 0),
  dicatat_oleh   INT REFERENCES staf(id_staf)
);

CREATE TABLE pengiriman (                                -- parcel ke client lewat Shopee
  id_pengiriman  INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  id_client      INT NOT NULL REFERENCES client(id_client),
  status         VARCHAR(25) NOT NULL DEFAULT 'MENUNGGU_CHECKOUT_SHOPEE' CHECK (status IN
                   ('MENUNGGU_CHECKOUT_SHOPEE','DIKEMAS','DIKIRIM','DITERIMA')),
  link_shopee    TEXT CHECK (link_shopee ~ '^https?://'),
  no_pesanan_shopee VARCHAR(40) UNIQUE,
  jenis_kemasan  VARCHAR(10) CHECK (jenis_kemasan IN ('KECIL','BESAR')),
  id_pembelian   INT REFERENCES pembelian_kemasan(id_pembelian),
  biaya_kemasan  NUMERIC(12,0) CHECK (biaya_kemasan >= 0),
  kurir          VARCHAR(40),
  resi           VARCHAR(60) UNIQUE,
  dikemas_pada   TIMESTAMPTZ,
  dikirim_pada   TIMESTAMPTZ,
  diterima_pada  TIMESTAMPTZ,
  CHECK (status NOT IN ('DIKIRIM','DITERIMA') OR resi IS NOT NULL)
);

-- ============ PESANAN ============
CREATE TABLE voucher_referral (
  id_voucher     INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  id_kode        INT NOT NULL REFERENCES kode_referral(id_kode),
  id_pesanan_pemicu INT NOT NULL UNIQUE,                 -- pesanan teman yang memakai kode (FK ditambah di bawah)
  berlaku_mulai  DATE,                                   -- tanggal paket teman diterima
  berlaku_sampai DATE,
  status         VARCHAR(12) NOT NULL DEFAULT 'BELUM_AKTIF' CHECK (status IN
                   ('BELUM_AKTIF','SIAP','DIPAKAI','KEDALUWARSA','BATAL')),
  CHECK (berlaku_sampai IS NULL OR berlaku_sampai >= berlaku_mulai)
);

CREATE TABLE pesanan (
  id_pesanan     INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  kode_pesanan   VARCHAR(14) NOT NULL UNIQUE CHECK (kode_pesanan ~ '^MWR-[0-9]{6}-[0-9]{3}$'),
  id_client      INT NOT NULL REFERENCES client(id_client),
  waktu_pesan    TIMESTAMPTZ NOT NULL DEFAULT now(),
  sumber         VARCHAR(10) NOT NULL DEFAULT 'WEB' CHECK (sumber IN ('FORM','WEB','DM_TIKTOK','WHATSAPP','MANUAL')),
  username_shopee VARCHAR(60) REFERENCES akun_shopee(username_shopee),
  id_kode_referral INT REFERENCES kode_referral(id_kode),   -- kode teman yang dipakai
  id_voucher     INT UNIQUE REFERENCES voucher_referral(id_voucher),
  diskon_referral NUMERIC(12,0) NOT NULL DEFAULT 0 CHECK (diskon_referral >= 0),
  dikonfirmasi_pada TIMESTAMPTZ,
  dikonfirmasi_oleh INT REFERENCES staf(id_staf),
  batas_bayar_dp TIMESTAMPTZ,
  tiba_gudang_pada DATE,
  id_pengiriman  INT REFERENCES pengiriman(id_pengiriman),
  catatan        TEXT,
  CHECK (id_kode_referral IS NULL OR id_voucher IS NULL),  -- tidak bisa digabung (BR-49)
  CHECK (batas_bayar_dp IS NULL OR batas_bayar_dp > dikonfirmasi_pada)
);
ALTER TABLE voucher_referral ADD CONSTRAINT fk_voucher_pemicu
  FOREIGN KEY (id_pesanan_pemicu) REFERENCES pesanan(id_pesanan);

CREATE TABLE baris_pesanan (
  id_pesanan     INT NOT NULL REFERENCES pesanan(id_pesanan) ON DELETE CASCADE,
  no_baris       INT NOT NULL CHECK (no_baris > 0),
  id_penawaran   INT REFERENCES penawaran(id_penawaran),
  tautan_custom  TEXT CHECK (tautan_custom ~ '^https?://'),
  harga_rmb_custom NUMERIC(10,2) CHECK (harga_rmb_custom > 0),
  qty            INT NOT NULL DEFAULT 1 CHECK (qty > 0),
  harga_satuan   NUMERIC(12,0) CHECK (harga_satuan >= 0),     -- snapshot (BR-26)
  modal_satuan   NUMERIC(12,0) CHECK (modal_satuan >= 0),     -- snapshot
  wajib_lunas    BOOLEAN NOT NULL DEFAULT false,              -- snapshot
  id_promo       INT REFERENCES promo(id_promo),
  status         VARCHAR(25) NOT NULL DEFAULT 'MENUNGGU_KONFIRMASI' CHECK (status IN
                   ('MENUNGGU_KONFIRMASI','MENUNGGU_PEMBAYARAN','SIAP_CHECKOUT','SUDAH_CHECKOUT',
                    'DI_GUDANG_CHINA','DALAM_PENERBANGAN','TIBA_DI_BATAM','BATAM_KE_GUDANG_ID',
                    'TIBA_DI_GUDANG_ID','DIKEMAS','DIKIRIM','SELESAI','DIBATALKAN','DIREFUND')),
  id_checkout    INT REFERENCES checkout_toko(id_checkout),
  id_batch       INT REFERENCES batch(id_batch),
  kondisi        VARCHAR(12) NOT NULL DEFAULT 'BELUM_DICEK' CHECK (kondisi IN ('BELUM_DICEK','AMAN','RUSAK','HILANG')),
  url_foto_kondisi TEXT CHECK (url_foto_kondisi ~ '^https?://'),
  diperbarui_pada TIMESTAMPTZ NOT NULL DEFAULT now(),
  catatan        TEXT,
  PRIMARY KEY (id_pesanan, no_baris),
  CHECK (num_nonnulls(id_penawaran, tautan_custom) = 1),       -- katalog ATAU custom CO (BR-24)
  CHECK (tautan_custom IS NULL OR harga_rmb_custom IS NOT NULL),
  CHECK (id_promo IS NULL OR id_penawaran IS NOT NULL)
);

CREATE TABLE pembayaran (
  id_pembayaran  INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  kode_pembayaran VARCHAR(10) NOT NULL UNIQUE CHECK (kode_pembayaran ~ '^PAY-[0-9]{4,6}$'),
  id_pesanan     INT NOT NULL REFERENCES pesanan(id_pesanan),
  jenis          VARCHAR(10) NOT NULL CHECK (jenis IN ('DP','PELUNASAN','DENDA','LAINNYA')),
  nominal        NUMERIC(12,0) NOT NULL CHECK (nominal > 0),
  metode         VARCHAR(5) NOT NULL CHECK (metode IN ('BCA','QRIS')),
  nama_pengirim  VARCHAR(100) NOT NULL,
  url_bukti      TEXT,
  waktu_kirim    TIMESTAMPTZ NOT NULL DEFAULT now(),
  status_verifikasi VARCHAR(13) NOT NULL DEFAULT 'MENUNGGU' CHECK (status_verifikasi IN ('MENUNGGU','TERVERIFIKASI','DITOLAK')),
  diverifikasi_oleh INT REFERENCES staf(id_staf),
  diverifikasi_pada TIMESTAMPTZ,
  catatan        TEXT,
  CHECK (status_verifikasi = 'MENUNGGU' OR diverifikasi_pada IS NOT NULL)
);

CREATE TABLE refund (
  id_refund      INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  id_pesanan     INT NOT NULL,
  no_baris       INT NOT NULL,
  alasan         VARCHAR(10) NOT NULL CHECK (alasan IN ('SOLD_OUT','RUSAK','HILANG','LAINNYA')),
  nominal        NUMERIC(12,0) NOT NULL CHECK (nominal > 0),
  metode         VARCHAR(5) NOT NULL CHECK (metode IN ('BCA','QRIS','EWALLET')),
  diterima_dari_shipper NUMERIC(12,0) CHECK (diterima_dari_shipper >= 0),
  diberikan_oleh INT REFERENCES staf(id_staf),
  waktu_refund   TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (id_pesanan, no_baris),
  FOREIGN KEY (id_pesanan, no_baris) REFERENCES baris_pesanan(id_pesanan, no_baris)
);

CREATE TABLE biaya_operasional (
  id_biaya       INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  tanggal        DATE NOT NULL DEFAULT CURRENT_DATE,
  kategori       VARCHAR(20) NOT NULL CHECK (kategori IN ('IKLAN','LANGGANAN','ALAT_TULIS','TRANSPORT','SELISIH_SHIPPER','LAINNYA')),
  nominal        NUMERIC(12,0) NOT NULL CHECK (nominal > 0),
  keterangan     TEXT,
  dicatat_oleh   INT REFERENCES staf(id_staf)
);

-- ============ RIWAYAT & AUDIT ============
CREATE TABLE riwayat_baris (
  id_riwayat     BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  id_pesanan     INT NOT NULL,
  no_baris       INT NOT NULL,
  status_lama    VARCHAR(25),
  status_baru    VARCHAR(25) NOT NULL,
  id_staf        INT REFERENCES staf(id_staf),           -- NULL = sistem / client
  waktu          TIMESTAMPTZ NOT NULL DEFAULT now(),
  FOREIGN KEY (id_pesanan, no_baris) REFERENCES baris_pesanan(id_pesanan, no_baris) ON DELETE CASCADE
);

CREATE TABLE log_audit (
  id_log         BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  nama_tabel     VARCHAR(40) NOT NULL,
  aksi           VARCHAR(6) NOT NULL CHECK (aksi IN ('INSERT','UPDATE','DELETE')),
  kunci          TEXT NOT NULL,
  data_lama      JSONB,
  data_baru      JSONB,
  id_staf        INT REFERENCES staf(id_staf),
  waktu          TIMESTAMPTZ NOT NULL DEFAULT now()
);

COMMIT;
