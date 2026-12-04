-- 02_indexes.sql  —  indeks untuk FK dan kolom filter yang sering dipakai
BEGIN;
CREATE INDEX idx_produk_rarity      ON produk(id_rarity);             -- MO-17 filter rarity
CREATE INDEX idx_produk_seri        ON produk(id_seri);               -- MO-17 filter seri
CREATE INDEX idx_produk_no_kartu    ON produk(no_kartu);              -- BR-04 penggabungan listing
CREATE INDEX idx_produk_karakter_k  ON produk_karakter(id_karakter);  -- MO-17 filter karakter
CREATE INDEX idx_penawaran_produk   ON penawaran(id_produk);
CREATE INDEX idx_penawaran_toko     ON penawaran(id_toko);            -- MO-18
CREATE INDEX idx_penawaran_shipper  ON penawaran(id_shipper);
CREATE INDEX idx_penawaran_status   ON penawaran(status) WHERE tampil_publik;   -- katalog publik
CREATE INDEX idx_tarif_shipper_aktif ON tarif_shipper(id_shipper, komponen, berlaku_mulai DESC);
CREATE INDEX idx_parameter_aktif    ON parameter(nama_parameter, berlaku_mulai DESC);
CREATE INDEX idx_pesanan_client     ON pesanan(id_client);            -- MO-19, MO-40
CREATE INDEX idx_pesanan_waktu      ON pesanan(waktu_pesan);          -- laporan periode
CREATE INDEX idx_pesanan_pengiriman ON pesanan(id_pengiriman);
CREATE INDEX idx_pesanan_ref        ON pesanan(id_kode_referral);     -- BR-48 kode dipakai 1x
CREATE UNIQUE INDEX uq_kode_sekali_pakai ON pesanan(id_kode_referral)
  WHERE id_kode_referral IS NOT NULL;                                -- BR-48
CREATE INDEX idx_baris_status       ON baris_pesanan(status);         -- antrian kerja per status
CREATE INDEX idx_baris_penawaran    ON baris_pesanan(id_penawaran);
CREATE INDEX idx_baris_checkout     ON baris_pesanan(id_checkout);
CREATE INDEX idx_baris_batch        ON baris_pesanan(id_batch);
CREATE INDEX idx_pembayaran_pesanan ON pembayaran(id_pesanan, status_verifikasi);
CREATE INDEX idx_riwayat_baris      ON riwayat_baris(id_pesanan, no_baris);
CREATE INDEX idx_log_audit_tabel    ON log_audit(nama_tabel, waktu);
CREATE INDEX idx_pengiriman_client  ON pengiriman(id_client);
CREATE INDEX idx_akun_shopee_client ON akun_shopee(id_client);
COMMIT;
