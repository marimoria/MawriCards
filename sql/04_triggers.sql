-- 04_triggers.sql  —  aturan bisnis lintas tabel (trigger) dan fungsi transaksi (RPC)
BEGIN;

-- Staf yang sedang login (NULL = sistem / client / SQL editor)
CREATE OR REPLACE FUNCTION fn_staf_aktif() RETURNS INT LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
    SELECT id_staf FROM staf WHERE auth_user_id = auth.uid() AND aktif
$$;
CREATE OR REPLACE FUNCTION fn_peran_aktif() RETURNS TEXT LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
    SELECT peran FROM staf WHERE auth_user_id = auth.uid() AND aktif
$$;

-- ---------- BR-22: client blacklist tidak bisa memesan ----------
CREATE OR REPLACE FUNCTION trg_pesanan_br22() RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
BEGIN
    IF (SELECT status FROM client WHERE id_client = NEW.id_client) = 'BLACKLIST' THEN
        RAISE EXCEPTION 'BR-22: client berstatus BLACKLIST tidak dapat memesan';
    END IF;
    IF NEW.username_shopee IS NOT NULL AND
          (SELECT id_client FROM akun_shopee WHERE username_shopee = NEW.username_shopee) <> NEW.id_client THEN
        RAISE EXCEPTION 'BR-20: akun Shopee % milik client lain', NEW.username_shopee;
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER br22_pesanan BEFORE INSERT ON pesanan
    FOR EACH ROW EXECUTE FUNCTION trg_pesanan_br22();

-- ---------- BR-47..49: kode referral & voucher ----------
CREATE OR REPLACE FUNCTION trg_pesanan_br48() RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
DECLARE k RECORD;
BEGIN
    IF NEW.id_kode_referral IS NOT NULL AND (TG_OP = 'INSERT' OR NEW.id_kode_referral IS DISTINCT FROM OLD.id_kode_referral) THEN
        SELECT kr.*, c.status AS st_client INTO k FROM kode_referral kr JOIN client c ON c.id_client = kr.id_client
          WHERE kr.id_kode = NEW.id_kode_referral;
        IF NOT EXISTS (SELECT 1 FROM event_referral WHERE NEW.waktu_pesan BETWEEN mulai AND selesai) THEN
            RAISE EXCEPTION 'BR-47: tidak ada event kode referral yang berjalan';
        END IF;
        IF NOT k.aktif OR k.st_client = 'BLACKLIST' THEN RAISE EXCEPTION 'BR-48: kode % diblokir', k.kode; END IF;
        IF k.id_client = NEW.id_client THEN RAISE EXCEPTION 'BR-48: tidak boleh memakai kode sendiri'; END IF;
        IF EXISTS (SELECT 1 FROM pesanan p JOIN kode_referral kr ON kr.id_kode = p.id_kode_referral
                                WHERE kr.id_client = NEW.id_client) THEN
            RAISE EXCEPTION 'BR-48: kode milik client ini sudah dipakai orang lain, tidak bisa memakai kode teman';
        END IF;
        IF EXISTS (SELECT 1 FROM pesanan p WHERE p.id_client = NEW.id_client AND p.id_kode_referral IS NOT NULL
                                  AND p.id_pesanan <> NEW.id_pesanan) THEN
            RAISE EXCEPTION 'BR-48: client ini sudah pernah memakai kode teman';
        END IF;
    END IF;
    IF NEW.id_voucher IS NOT NULL AND (TG_OP = 'INSERT' OR NEW.id_voucher IS DISTINCT FROM OLD.id_voucher) THEN
        IF NOT EXISTS (SELECT 1 FROM voucher_referral v JOIN kode_referral kr ON kr.id_kode = v.id_kode
                                        WHERE v.id_voucher = NEW.id_voucher AND kr.id_client = NEW.id_client AND v.status = 'SIAP'
                                            AND CURRENT_DATE BETWEEN v.berlaku_mulai AND v.berlaku_sampai) THEN
            RAISE EXCEPTION 'BR-49: voucher tidak siap dipakai atau bukan milik client ini';
        END IF;
        UPDATE voucher_referral SET status = 'DIPAKAI' WHERE id_voucher = NEW.id_voucher;
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER br48_pesanan BEFORE INSERT OR UPDATE OF id_kode_referral, id_voucher ON pesanan
    FOR EACH ROW EXECUTE FUNCTION trg_pesanan_br48();

-- Saat kode teman dipakai, voucher pemilik kode dibuat (BELUM_AKTIF sampai paket teman diterima)
CREATE OR REPLACE FUNCTION trg_pesanan_br49() RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
BEGIN
    IF NEW.id_kode_referral IS NOT NULL THEN
        INSERT INTO voucher_referral (id_kode, id_pesanan_pemicu) VALUES (NEW.id_kode_referral, NEW.id_pesanan)
        ON CONFLICT (id_pesanan_pemicu) DO NOTHING;
    END IF;
    RETURN NULL;
END $$;
CREATE TRIGGER br49_pesanan AFTER INSERT OR UPDATE OF id_kode_referral ON pesanan
    FOR EACH ROW EXECUTE FUNCTION trg_pesanan_br49();

-- ---------- BR-26, BR-50: snapshot harga, modal, wajib lunas, dan kuota promo ----------
CREATE OR REPLACE FUNCTION trg_baris_br26() RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
DECLARE v RECORD; pr RECORD; s INT;
BEGIN
    IF NEW.no_baris IS NULL THEN
        SELECT COALESCE(MAX(no_baris),0) + 1 INTO NEW.no_baris FROM baris_pesanan WHERE id_pesanan = NEW.id_pesanan;
    END IF;
    IF NEW.id_penawaran IS NOT NULL THEN
        SELECT * INTO v FROM v_penawaran_harga WHERE id_penawaran = NEW.id_penawaran;
        IF v.status_akhir <> 'TERSEDIA' THEN RAISE EXCEPTION 'BR-05: % berstatus %', v.kode_produk, v.status_akhir; END IF;
        NEW.modal_satuan := v.modal_estimasi;
        NEW.wajib_lunas  := v.wajib_lunas;
        NEW.harga_satuan := COALESCE(NEW.harga_satuan, v.harga_jual);
        IF NEW.id_promo IS NOT NULL THEN
            IF (SELECT id_kode_referral IS NOT NULL OR id_voucher IS NOT NULL FROM pesanan WHERE id_pesanan = NEW.id_pesanan) THEN
                RAISE EXCEPTION 'BR-50: promo tidak dapat digabung dengan kode referral atau voucher';
            END IF;
            SELECT * INTO pr FROM v_promo_sisa WHERE id_promo = NEW.id_promo AND id_penawaran = NEW.id_penawaran;
            IF NOT FOUND OR NOT pr.aktif OR NOT pr.berjalan OR pr.sisa < NEW.qty THEN
                RAISE EXCEPTION 'BR-50: kuota promo untuk % tidak cukup atau promo tidak berjalan', v.kode_produk;
            END IF;
            NEW.harga_satuan := pr.harga_promo;
            IF pr.boleh_dp THEN NEW.wajib_lunas := false; END IF;
        END IF;
    ELSE                                                  -- custom CO: modal via CiG; harga dihitung saat konfirmasi
        SELECT id_shipper INTO s FROM shipper WHERE nama_shipper = 'CiG Logistics';
        NEW.modal_satuan := fn_modal_estimasi(s, NEW.harga_rmb_custom, 1);
        NEW.wajib_lunas  := false;
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER br26_baris_pesanan BEFORE INSERT ON baris_pesanan
    FOR EACH ROW EXECUTE FUNCTION trg_baris_br26();

-- Snapshot tidak boleh diubah setelah pesanan dikonfirmasi, kecuali oleh Owner
CREATE OR REPLACE FUNCTION trg_baris_br26_kunci() RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
BEGIN
    IF (NEW.harga_satuan, NEW.modal_satuan, NEW.qty) IS DISTINCT FROM (OLD.harga_satuan, OLD.modal_satuan, OLD.qty)
          AND OLD.status <> 'MENUNGGU_KONFIRMASI' AND COALESCE(fn_peran_aktif(),'') <> 'OWNER' AND auth.uid() IS NOT NULL THEN
        RAISE EXCEPTION 'BR-26: harga dan jumlah terkunci setelah konfirmasi (hanya Owner yang dapat mengoreksi)';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER br26_baris_pesanan_kunci BEFORE UPDATE OF harga_satuan, modal_satuan, qty ON baris_pesanan
    FOR EACH ROW EXECUTE FUNCTION trg_baris_br26_kunci();

-- ---------- BR-38: transisi status baris + riwayat ----------
CREATE OR REPLACE FUNCTION trg_baris_br38() RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
DECLARE o INT := fn_urutan_status(OLD.status); n INT := fn_urutan_status(NEW.status);
BEGIN
    IF NEW.status = OLD.status THEN RETURN NEW; END IF;
    IF OLD.status IN ('SELESAI','DIBATALKAN','DIREFUND') THEN
        RAISE EXCEPTION 'BR-38: baris berstatus % sudah final', OLD.status;
    ELSIF NEW.status = 'DIBATALKAN' AND o > fn_urutan_status('SIAP_CHECKOUT') THEN
        RAISE EXCEPTION 'BR-30: baris yang sudah di-checkout tidak dapat dibatalkan, gunakan refund';
    ELSIF NEW.status = 'DIREFUND' AND NOT EXISTS (SELECT 1 FROM refund WHERE id_pesanan = NEW.id_pesanan AND no_baris = NEW.no_baris) THEN
        RAISE EXCEPTION 'BR-36: catat refund terlebih dahulu';
    ELSIF NEW.status NOT IN ('DIBATALKAN','DIREFUND') AND n < o THEN
        RAISE EXCEPTION 'BR-38: status tidak boleh mundur (% ke %)', OLD.status, NEW.status;
    ELSIF NEW.status = 'SUDAH_CHECKOUT' AND NEW.id_checkout IS NULL THEN
        RAISE EXCEPTION 'BR-15: baris SUDAH_CHECKOUT harus punya checkout';
    ELSIF n BETWEEN fn_urutan_status('DALAM_PENERBANGAN') AND fn_urutan_status('TIBA_DI_GUDANG_ID') AND NEW.id_batch IS NULL THEN
        RAISE EXCEPTION 'BR-16: baris harus masuk batch sebelum %', NEW.status;
    ELSIF n >= fn_urutan_status('DIKEMAS') AND n <= fn_urutan_status('SELESAI') AND NEW.kondisi = 'BELUM_DICEK' THEN
        RAISE EXCEPTION 'BR-41: kondisi barang harus dicek sebelum dikemas';
    END IF;
    NEW.diperbarui_pada := now();
    INSERT INTO riwayat_baris (id_pesanan, no_baris, status_lama, status_baru, id_staf)
    VALUES (NEW.id_pesanan, NEW.no_baris, OLD.status, NEW.status, fn_staf_aktif());
    RETURN NEW;
END $$;
CREATE TRIGGER br38_baris_pesanan BEFORE UPDATE OF status ON baris_pesanan
    FOR EACH ROW EXECUTE FUNCTION trg_baris_br38();

-- BR-41: tanggal tiba pesanan terisi saat semua baris aktif sudah di gudang Indonesia
CREATE OR REPLACE FUNCTION trg_baris_br41() RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM baris_pesanan WHERE id_pesanan = NEW.id_pesanan
                                      AND status NOT IN ('DIBATALKAN','DIREFUND')
                                      AND fn_urutan_status(status) < fn_urutan_status('TIBA_DI_GUDANG_ID'))
          AND EXISTS (SELECT 1 FROM baris_pesanan WHERE id_pesanan = NEW.id_pesanan AND status NOT IN ('DIBATALKAN','DIREFUND')) THEN
        UPDATE pesanan SET tiba_gudang_pada = CURRENT_DATE WHERE id_pesanan = NEW.id_pesanan AND tiba_gudang_pada IS NULL;
    END IF;
    RETURN NULL;
END $$;
CREATE TRIGGER br41_baris_pesanan AFTER UPDATE OF status ON baris_pesanan
    FOR EACH ROW EXECUTE FUNCTION trg_baris_br41();

-- ---------- BR-15, BR-18: konsistensi shipper pada checkout dan batch ----------
CREATE OR REPLACE FUNCTION trg_baris_br15() RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
DECLARE sh INT;
BEGIN
    SELECT COALESCE(pw.id_shipper, (SELECT id_shipper FROM shipper WHERE nama_shipper = 'CiG Logistics'))
        INTO sh FROM (SELECT NEW.id_penawaran AS idp) x LEFT JOIN penawaran pw ON pw.id_penawaran = x.idp;
    IF NEW.id_checkout IS NOT NULL AND NEW.id_checkout IS DISTINCT FROM OLD.id_checkout THEN
        IF OLD.status <> 'SIAP_CHECKOUT' THEN RAISE EXCEPTION 'BR-14: hanya baris SIAP_CHECKOUT yang dapat di-checkout'; END IF;
        IF (SELECT id_shipper FROM checkout_toko WHERE id_checkout = NEW.id_checkout) <> sh THEN
            RAISE EXCEPTION 'BR-15: shipper baris berbeda dengan shipper checkout';
        END IF;
        IF NEW.status = 'SIAP_CHECKOUT' THEN NEW.status := 'SUDAH_CHECKOUT'; END IF;
    END IF;
    IF NEW.id_batch IS NOT NULL AND NEW.id_batch IS DISTINCT FROM OLD.id_batch THEN
        IF (SELECT status FROM batch WHERE id_batch = NEW.id_batch) <> 'MENGUMPULKAN' THEN
            RAISE EXCEPTION 'BR-16: batch sudah dimuat, tidak menerima barang baru';
        END IF;
        IF (SELECT id_shipper FROM batch WHERE id_batch = NEW.id_batch) <> sh THEN
            RAISE EXCEPTION 'BR-18: shipper baris berbeda dengan shipper batch';
        END IF;
        IF fn_urutan_status(NEW.status) < fn_urutan_status('SUDAH_CHECKOUT') THEN
            RAISE EXCEPTION 'BR-16: baris belum di-checkout';
        END IF;
        IF NEW.status = 'SUDAH_CHECKOUT' THEN NEW.status := 'DI_GUDANG_CHINA'; END IF;
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER br15_baris_pesanan BEFORE UPDATE OF id_checkout, id_batch ON baris_pesanan
    FOR EACH ROW EXECUTE FUNCTION trg_baris_br15();

-- ---------- BR-16, BR-39: status batch, minimal 1 kg, status baris ikut ----------
CREATE OR REPLACE FUNCTION trg_batch_br39() RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
DECLARE berat NUMERIC; urut TEXT[] := ARRAY['MENGUMPULKAN','DALAM_PENERBANGAN','TIBA_DI_BATAM','BATAM_KE_GUDANG_ID','TIBA_DI_GUDANG_ID'];
BEGIN
    IF NEW.status = OLD.status THEN RETURN NEW; END IF;
    IF array_position(urut, NEW.status) < array_position(urut, OLD.status) THEN
        RAISE EXCEPTION 'BR-39: status batch tidak boleh mundur';
    END IF;
    IF OLD.status = 'MENGUMPULKAN' THEN
        SELECT berat_estimasi_kg INTO berat FROM v_batch_progres WHERE id_batch = NEW.id_batch;
        IF berat < fn_param('MIN_BERAT_BATCH_KG') AND NOT NEW.muat_di_bawah_minimum THEN
            RAISE EXCEPTION 'BR-16: berat batch % kg di bawah minimum % kg (tandai muat_di_bawah_minimum bila Owner setuju)',
                berat, fn_param('MIN_BERAT_BATCH_KG');
        END IF;
        NEW.tanggal_loading := COALESCE(NEW.tanggal_loading, CURRENT_DATE);
    END IF;
    IF NEW.status = 'TIBA_DI_GUDANG_ID' THEN NEW.tanggal_tiba := COALESCE(NEW.tanggal_tiba, CURRENT_DATE); END IF;
    UPDATE baris_pesanan SET status = NEW.status
      WHERE id_batch = NEW.id_batch AND status NOT IN ('DIBATALKAN','DIREFUND')
          AND fn_urutan_status(status) < fn_urutan_status(NEW.status);
    RETURN NEW;
END $$;
CREATE TRIGGER br39_batch BEFORE UPDATE OF status ON batch
    FOR EACH ROW EXECUTE FUNCTION trg_batch_br39();

-- ---------- BR-27, BR-31, BR-32: pembayaran ----------
CREATE OR REPLACE FUNCTION trg_pembayaran_br27() RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
BEGIN
    IF (SELECT dikonfirmasi_pada FROM pesanan WHERE id_pesanan = NEW.id_pesanan) IS NULL THEN
        RAISE EXCEPTION 'BR-27: pesanan belum dikonfirmasi stoknya, client belum boleh membayar';
    END IF;
    IF NEW.kode_pembayaran IS NULL THEN
        SELECT 'PAY-' || lpad((COALESCE(MAX(substr(kode_pembayaran,5)::int),0) + 1)::text, 4, '0')
            INTO NEW.kode_pembayaran FROM pembayaran;
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER br27_pembayaran BEFORE INSERT ON pembayaran
    FOR EACH ROW EXECUTE FUNCTION trg_pembayaran_br27();

CREATE OR REPLACE FUNCTION trg_pembayaran_br31() RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
DECLARE t RECORD;
BEGIN
    IF NEW.status_verifikasi <> OLD.status_verifikasi THEN
        IF OLD.status_verifikasi <> 'MENUNGGU' AND COALESCE(fn_peran_aktif(),'') <> 'OWNER' AND auth.uid() IS NOT NULL THEN
            RAISE EXCEPTION 'BR-60: koreksi verifikasi pembayaran hanya oleh Owner';
        END IF;
        NEW.diverifikasi_pada := now();
        NEW.diverifikasi_oleh := COALESCE(NEW.diverifikasi_oleh, fn_staf_aktif());
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER br31_pembayaran BEFORE UPDATE OF status_verifikasi ON pembayaran
    FOR EACH ROW EXECUTE FUNCTION trg_pembayaran_br31();

CREATE OR REPLACE FUNCTION trg_pembayaran_br32() RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
DECLARE t RECORD;
BEGIN
    IF NEW.status_verifikasi = 'TERVERIFIKASI' THEN
        SELECT dibayar, dp_minimum INTO t FROM v_pesanan_tagihan WHERE id_pesanan = NEW.id_pesanan;
        IF t.dibayar >= t.dp_minimum AND t.dibayar > 0 THEN
            UPDATE baris_pesanan SET status = 'SIAP_CHECKOUT'
              WHERE id_pesanan = NEW.id_pesanan AND status = 'MENUNGGU_PEMBAYARAN';
        END IF;
    END IF;
    RETURN NULL;
END $$;
CREATE TRIGGER br32_pembayaran AFTER INSERT OR UPDATE OF status_verifikasi ON pembayaran
    FOR EACH ROW EXECUTE FUNCTION trg_pembayaran_br32();

-- ---------- BR-36: refund ----------
CREATE OR REPLACE FUNCTION trg_refund_br36() RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
DECLARE b RECORD;
BEGIN
    SELECT * INTO b FROM baris_pesanan WHERE id_pesanan = NEW.id_pesanan AND no_baris = NEW.no_baris;
    IF b.tautan_custom IS NOT NULL AND NEW.alasan <> 'LAINNYA' THEN
        RAISE EXCEPTION 'BR-36: custom CO (toko pilihan client) tidak mendapat garansi refund';
    END IF;
    IF NEW.nominal > b.qty * b.harga_satuan THEN
        RAISE EXCEPTION 'BR-36: refund melebihi nilai baris';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER br36_refund BEFORE INSERT ON refund
    FOR EACH ROW EXECUTE FUNCTION trg_refund_br36();

CREATE OR REPLACE FUNCTION trg_refund_br36_status() RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
BEGIN
    UPDATE baris_pesanan SET status = 'DIREFUND' WHERE id_pesanan = NEW.id_pesanan AND no_baris = NEW.no_baris;
    -- BR-49: voucher pemilik kode batal bila pesanan teman di-refund penuh
    IF NOT EXISTS (SELECT 1 FROM baris_pesanan WHERE id_pesanan = NEW.id_pesanan AND status NOT IN ('DIBATALKAN','DIREFUND')) THEN
        UPDATE voucher_referral SET status = 'BATAL'
          WHERE id_pesanan_pemicu = NEW.id_pesanan AND status IN ('BELUM_AKTIF','SIAP');
    END IF;
    RETURN NULL;
END $$;
CREATE TRIGGER br36_refund_status AFTER INSERT ON refund
    FOR EACH ROW EXECUTE FUNCTION trg_refund_br36_status();

-- ---------- BR-42..45: pengiriman ----------
CREATE OR REPLACE FUNCTION trg_pesanan_br43() RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
DECLARE t RECORD;
BEGIN
    IF NEW.id_pengiriman IS NOT NULL AND NEW.id_pengiriman IS DISTINCT FROM OLD.id_pengiriman THEN
        IF (SELECT id_client FROM pengiriman WHERE id_pengiriman = NEW.id_pengiriman) <> NEW.id_client THEN
            RAISE EXCEPTION 'BR-43: pengiriman milik client lain';
        END IF;
        SELECT status_bayar, progres_pesanan INTO t FROM v_pesanan_tagihan WHERE id_pesanan = NEW.id_pesanan;
        IF t.status_bayar <> 'LUNAS' THEN RAISE EXCEPTION 'BR-42: pesanan % belum lunas', NEW.kode_pesanan; END IF;
        IF t.progres_pesanan <> 'TIBA_DI_GUDANG_ID' THEN
            RAISE EXCEPTION 'BR-42: semua barang pesanan % belum tiba di gudang Indonesia', NEW.kode_pesanan;
        END IF;
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER br43_pesanan BEFORE UPDATE OF id_pengiriman ON pesanan
    FOR EACH ROW EXECUTE FUNCTION trg_pesanan_br43();

CREATE OR REPLACE FUNCTION trg_pengiriman_br44() RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $$
DECLARE pk RECORD; st_baris TEXT;
    urut TEXT[] := ARRAY['MENUNGGU_CHECKOUT_SHOPEE','DIKEMAS','DIKIRIM','DITERIMA'];
BEGIN
    IF NEW.status = OLD.status THEN RETURN NEW; END IF;
    IF array_position(urut, NEW.status) < array_position(urut, OLD.status) THEN
        RAISE EXCEPTION 'BR-44: status pengiriman tidak boleh mundur';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pesanan WHERE id_pengiriman = NEW.id_pengiriman) THEN
        RAISE EXCEPTION 'BR-43: pengiriman belum memuat pesanan';
    END IF;
    IF NEW.status = 'DIKEMAS' THEN
        IF NEW.no_pesanan_shopee IS NULL THEN RAISE EXCEPTION 'BR-42: client belum checkout ongkir di Shopee'; END IF;
        IF NEW.jenis_kemasan IS NULL THEN RAISE EXCEPTION 'BR-45: pilih jenis kemasan'; END IF;
        SELECT * INTO pk FROM v_stok_kemasan WHERE jenis = NEW.jenis_kemasan AND sisa > 0
          ORDER BY tanggal_beli, id_pembelian LIMIT 1;                 -- FIFO
        IF NOT FOUND THEN RAISE EXCEPTION 'BR-45: stok kemasan % habis', NEW.jenis_kemasan; END IF;
        NEW.id_pembelian := pk.id_pembelian; NEW.biaya_kemasan := pk.biaya_per_unit; NEW.dikemas_pada := now();
        st_baris := 'DIKEMAS';
    ELSIF NEW.status = 'DIKIRIM' THEN NEW.dikirim_pada := now(); st_baris := 'DIKIRIM';
    ELSIF NEW.status = 'DITERIMA' THEN
        NEW.diterima_pada := now(); st_baris := 'SELESAI';
        -- BR-49: voucher pemilik kode aktif saat paket teman diterima
        UPDATE voucher_referral v SET status = 'SIAP', berlaku_mulai = CURRENT_DATE,
                      berlaku_sampai = CURRENT_DATE + (SELECT COALESCE(MAX(masa_voucher_hari),30) FROM event_referral)
          WHERE v.status = 'BELUM_AKTIF' AND v.id_pesanan_pemicu IN (SELECT id_pesanan FROM pesanan WHERE id_pengiriman = NEW.id_pengiriman);
    END IF;
    UPDATE baris_pesanan SET status = st_baris
      WHERE id_pesanan IN (SELECT id_pesanan FROM pesanan WHERE id_pengiriman = NEW.id_pengiriman)
          AND status NOT IN ('DIBATALKAN','DIREFUND');
    RETURN NEW;
END $$;
CREATE TRIGGER br44_pengiriman BEFORE UPDATE OF status ON pengiriman
    FOR EACH ROW EXECUTE FUNCTION trg_pengiriman_br44();

-- ---------- BR-60: log audit generik ----------
CREATE OR REPLACE FUNCTION trg_log_audit() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE kunci TEXT;
BEGIN
    kunci := CASE WHEN TG_OP = 'DELETE' THEN (to_jsonb(OLD) ->> TG_ARGV[0]) ELSE (to_jsonb(NEW) ->> TG_ARGV[0]) END;
    INSERT INTO log_audit (nama_tabel, aksi, kunci, data_lama, data_baru, id_staf)
    VALUES (TG_TABLE_NAME, TG_OP, COALESCE(kunci,'?'),
                    CASE WHEN TG_OP <> 'INSERT' THEN to_jsonb(OLD) END,
                    CASE WHEN TG_OP <> 'DELETE' THEN to_jsonb(NEW) END, fn_staf_aktif());
    RETURN NULL;
END $$;
CREATE TRIGGER audit_pembayaran AFTER INSERT OR UPDATE OR DELETE ON pembayaran FOR EACH ROW EXECUTE FUNCTION trg_log_audit('id_pembayaran');
CREATE TRIGGER audit_refund     AFTER INSERT OR UPDATE OR DELETE ON refund     FOR EACH ROW EXECUTE FUNCTION trg_log_audit('id_refund');
CREATE TRIGGER audit_penawaran  AFTER UPDATE OR DELETE ON penawaran            FOR EACH ROW EXECUTE FUNCTION trg_log_audit('kode_produk');
CREATE TRIGGER audit_tarif      AFTER INSERT OR UPDATE OR DELETE ON tarif_shipper FOR EACH ROW EXECUTE FUNCTION trg_log_audit('id_tarif');
CREATE TRIGGER audit_parameter  AFTER INSERT OR UPDATE OR DELETE ON parameter  FOR EACH ROW EXECUTE FUNCTION trg_log_audit('id_parameter');
CREATE TRIGGER audit_batch      AFTER UPDATE ON batch                          FOR EACH ROW EXECUTE FUNCTION trg_log_audit('kode_batch');
CREATE TRIGGER audit_pengiriman AFTER UPDATE ON pengiriman                     FOR EACH ROW EXECUTE FUNCTION trg_log_audit('id_pengiriman');
CREATE TRIGGER audit_client     AFTER UPDATE OF status ON client               FOR EACH ROW EXECUTE FUNCTION trg_log_audit('username_tiktok');

-- =================== FUNGSI TRANSAKSI (dipanggil situs web) ===================

-- TR-05: client membuat pesanan dari situs (Create). Tidak perlu login.
-- p_items: [{"kode":"MC-0012","qty":2}], p_custom: [{"link":"https://...","rmb":25}]
CREATE OR REPLACE FUNCTION fn_buat_pesanan(
    p_username TEXT, p_nama TEXT, p_wa TEXT, p_email TEXT, p_shopee TEXT,
    p_items JSONB, p_custom JSONB DEFAULT '[]', p_kode_ref TEXT DEFAULT NULL,
    p_pakai_voucher BOOLEAN DEFAULT false, p_catatan TEXT DEFAULT NULL, p_sumber TEXT DEFAULT 'WEB')
RETURNS TEXT LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
    v_user TEXT := lower(regexp_replace(trim(p_username), '^@+', ''));
    v_wa   TEXT := regexp_replace(regexp_replace(p_wa, '[^0-9]', '', 'g'), '^62', '0');
    v_client INT; v_pesanan INT; v_kode TEXT; v_ref INT; v_voucher INT; it JSONB; v_pw INT; v_promo INT; v_qty INT; v_sisa INT;
    v_prefix TEXT := 'MWR-' || to_char(now() AT TIME ZONE 'Asia/Jakarta', 'YYMMDD') || '-';
BEGIN
    IF jsonb_array_length(COALESCE(p_items,'[]')) + jsonb_array_length(COALESCE(p_custom,'[]')) = 0 THEN
        RAISE EXCEPTION 'Pesanan kosong';
    END IF;
    INSERT INTO client (username_tiktok, nama_penerima, no_whatsapp, email, auth_user_id)
    VALUES (v_user, p_nama, v_wa, NULLIF(trim(p_email),''), auth.uid())
    ON CONFLICT (lower(username_tiktok)) DO UPDATE
        SET nama_penerima = EXCLUDED.nama_penerima, no_whatsapp = EXCLUDED.no_whatsapp,
                email = COALESCE(EXCLUDED.email, client.email), auth_user_id = COALESCE(client.auth_user_id, EXCLUDED.auth_user_id)
    RETURNING id_client INTO v_client;
    IF NULLIF(trim(p_shopee),'') IS NOT NULL THEN
        INSERT INTO akun_shopee (username_shopee, id_client) VALUES (lower(trim(p_shopee)), v_client) ON CONFLICT DO NOTHING;
    END IF;
    IF NULLIF(trim(p_kode_ref),'') IS NOT NULL THEN
        SELECT id_kode INTO v_ref FROM kode_referral WHERE kode = upper(trim(p_kode_ref));
        IF v_ref IS NULL THEN RAISE EXCEPTION 'Kode referral % tidak ditemukan', p_kode_ref; END IF;
    ELSIF p_pakai_voucher THEN
        SELECT v.id_voucher INTO v_voucher FROM voucher_referral v JOIN kode_referral k ON k.id_kode = v.id_kode
          WHERE k.id_client = v_client AND v.status = 'SIAP' AND CURRENT_DATE BETWEEN v.berlaku_mulai AND v.berlaku_sampai LIMIT 1;
    END IF;
    PERFORM pg_advisory_xact_lock(hashtext(v_prefix));
    SELECT v_prefix || lpad((COALESCE(MAX(substr(kode_pesanan,12)::int),0) + 1)::text, 3, '0')
        INTO v_kode FROM pesanan WHERE kode_pesanan LIKE v_prefix || '%';
    INSERT INTO pesanan (kode_pesanan, id_client, sumber, username_shopee, id_kode_referral, id_voucher, catatan)
    VALUES (v_kode, v_client, p_sumber, NULLIF(lower(trim(p_shopee)),''), v_ref, v_voucher, p_catatan)
    RETURNING id_pesanan INTO v_pesanan;
    FOR it IN SELECT * FROM jsonb_array_elements(COALESCE(p_items,'[]')) LOOP
        SELECT id_penawaran INTO v_pw FROM penawaran WHERE kode_produk = upper(it->>'kode');
        IF v_pw IS NULL THEN RAISE EXCEPTION 'Kode % tidak ada di katalog', it->>'kode'; END IF;
        v_qty := COALESCE((it->>'qty')::int, 1);
        -- promo klaim otomatis bila tidak memakai kode/voucher; sisa qty memakai harga normal
        SELECT ps.id_promo, ps.sisa INTO v_promo, v_sisa FROM v_promo_sisa ps
          WHERE ps.id_penawaran = v_pw AND ps.aktif AND ps.berjalan AND ps.sisa > 0 LIMIT 1;
        IF v_promo IS NOT NULL AND v_ref IS NULL AND v_voucher IS NULL THEN
            INSERT INTO baris_pesanan (id_pesanan, id_penawaran, qty, id_promo) VALUES (v_pesanan, v_pw, least(v_qty, v_sisa), v_promo);
            IF v_qty > v_sisa THEN
                INSERT INTO baris_pesanan (id_pesanan, id_penawaran, qty, catatan) VALUES (v_pesanan, v_pw, v_qty - v_sisa, 'Kuota promo habis, harga normal');
            END IF;
        ELSE
            INSERT INTO baris_pesanan (id_pesanan, id_penawaran, qty) VALUES (v_pesanan, v_pw, v_qty);
        END IF;
    END LOOP;
    FOR it IN SELECT * FROM jsonb_array_elements(COALESCE(p_custom,'[]')) LOOP
        INSERT INTO baris_pesanan (id_pesanan, tautan_custom, harga_rmb_custom, qty)
        VALUES (v_pesanan, it->>'link', (it->>'rmb')::numeric, COALESCE((it->>'qty')::int,1));
    END LOOP;
    RETURN v_kode;
END $$;

-- TR-08: konfirmasi stok oleh CS. Baris yang habis dibatalkan lebih dulu; harga custom dan diskon dihitung, DP 24 jam.
CREATE OR REPLACE FUNCTION fn_konfirmasi_pesanan(p_kode TEXT) RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE p RECORD; tot_rmb NUMERIC; fee NUMERIC; sub NUMERIC; ev RECORD; v_disk NUMERIC := 0;
BEGIN
    IF COALESCE(fn_peran_aktif(),'') NOT IN ('OWNER','CS') AND auth.uid() IS NOT NULL THEN
        RAISE EXCEPTION 'BR-55: hanya CS atau Owner yang mengonfirmasi pesanan';
    END IF;
    SELECT * INTO p FROM pesanan WHERE kode_pesanan = p_kode FOR UPDATE;
    IF p.dikonfirmasi_pada IS NOT NULL THEN RAISE EXCEPTION 'Pesanan % sudah dikonfirmasi', p_kode; END IF;
    SELECT COALESCE(SUM(qty * harga_rmb_custom),0) INTO tot_rmb FROM baris_pesanan
      WHERE id_pesanan = p.id_pesanan AND tautan_custom IS NOT NULL AND status <> 'DIBATALKAN';
    SELECT persen_fee INTO fee FROM tingkat_fee_custom WHERE min_total_rmb <= tot_rmb AND berlaku_mulai <= now()
      ORDER BY min_total_rmb DESC, berlaku_mulai DESC LIMIT 1;
    UPDATE baris_pesanan SET harga_satuan = ceil(harga_rmb_custom * fn_param('KURS_CUSTOM') * (1 + COALESCE(fee,20)/100) / fn_param('PEMBULATAN')) * fn_param('PEMBULATAN')
      WHERE id_pesanan = p.id_pesanan AND tautan_custom IS NOT NULL;
    UPDATE baris_pesanan SET status = 'MENUNGGU_PEMBAYARAN'
      WHERE id_pesanan = p.id_pesanan AND status = 'MENUNGGU_KONFIRMASI';
    SELECT COALESCE(SUM(qty*harga_satuan),0) INTO sub FROM baris_pesanan WHERE id_pesanan = p.id_pesanan AND status <> 'DIBATALKAN';
    SELECT * INTO ev FROM event_referral WHERE p.waktu_pesan BETWEEN mulai AND selesai ORDER BY mulai DESC LIMIT 1;
    IF (p.id_kode_referral IS NOT NULL OR p.id_voucher IS NOT NULL) AND ev.id_event IS NOT NULL AND sub >= ev.min_belanja THEN
        v_disk := least(round(sub * ev.persen_diskon / 100), ev.maks_potongan);
    END IF;
    UPDATE pesanan SET dikonfirmasi_pada = now(), dikonfirmasi_oleh = fn_staf_aktif(), diskon_referral = v_disk,
                  batas_bayar_dp = now() + make_interval(hours => fn_param('BATAS_BAYAR_DP_JAM')::int)
      WHERE id_pesanan = p.id_pesanan;
END $$;

-- TR-11: tandai/batalkan pesanan yang lewat batas bayar DP (dijalankan pg_cron tiap jam bila AUTO_BATAL = 1)
CREATE OR REPLACE FUNCTION fn_batalkan_lewat_batas_dp() RETURNS INT
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE n INT := 0;
BEGIN
    IF COALESCE(fn_param('AUTO_BATAL'),0) <> 1 THEN RETURN 0; END IF;
    UPDATE baris_pesanan b SET status = 'DIBATALKAN', catatan = COALESCE(b.catatan || ' | ','') || 'Lewat batas bayar DP'
        FROM v_pesanan_tagihan t
      WHERE t.id_pesanan = b.id_pesanan AND b.status = 'MENUNGGU_PEMBAYARAN'
          AND t.batas_bayar_dp < now() AND t.dibayar = 0;
    GET DIAGNOSTICS n = ROW_COUNT;
    RETURN n;
END $$;

-- Cek status pesanan publik (Read) tanpa login: kode pesanan + 4 digit terakhir WhatsApp
CREATE OR REPLACE FUNCTION fn_cek_pesanan(p_kode TEXT, p_wa4 TEXT)
RETURNS TABLE (kode_pesanan TEXT, progres TEXT, status_bayar TEXT, total NUMERIC, dibayar NUMERIC, sisa NUMERIC,
                              dp_minimum NUMERIC, batas_bayar_dp TIMESTAMPTZ, batas_pelunasan DATE, item JSONB)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
    SELECT t.kode_pesanan, t.progres_pesanan, t.status_bayar, t.total_tagihan, t.dibayar, t.sisa_tagihan, t.dp_minimum,
                  t.batas_bayar_dp, t.batas_pelunasan,
                  (SELECT jsonb_agg(jsonb_build_object('produk', COALESCE(pw.kode_produk,'CUSTOM'), 'qty', b.qty,
                                  'harga', b.harga_satuan, 'status', b.status, 'kondisi', b.kondisi, 'foto', b.url_foto_kondisi) ORDER BY b.no_baris)
                        FROM baris_pesanan b LEFT JOIN penawaran pw ON pw.id_penawaran = b.id_penawaran WHERE b.id_pesanan = t.id_pesanan)
    FROM v_pesanan_tagihan t JOIN client c ON c.id_client = t.id_client
    WHERE t.kode_pesanan = upper(p_kode) AND right(c.no_whatsapp, 4) = p_wa4
$$;

COMMIT;
