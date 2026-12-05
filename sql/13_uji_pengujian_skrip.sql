-- 13_uji_pengujian_skrip.sql  —  skrip uji yang ditampilkan di slide 36-38 (bukan migrasi, tidak mengubah skema)
-- Jalankan SATU blok per kali di Supabase SQL Editor. Tiap blok dibuka BEGIN dan ditutup ROLLBACK,
-- jadi data asli tidak berubah. Blok penolakan berhenti di error BR-xx (transaksi batal otomatis).
-- Kode MWR-261206-001 / PAY-0003 / DP 74500 sesuai tanggal 6 Des 2026; sesuaikan bila dijalankan di hari lain,
-- atau pakai versi otomatis: SELECT * FROM uji.alur_valid(); SELECT * FROM uji.aturan_ditolak();

-- UJI 1: alur pesanan yang benar harus DITERIMA (data dummy, di-ROLLBACK)
begin;
-- 1. Client memesan 2 produk katalog
select fn_buat_pesanan('pony.fan01', 'Pony Fan', '081200000001', null, null,
       '[{"kode":"MC-0001","qty":1}, {"kode":"MC-0003","qty":1}]');
-- 2. CS konfirmasi stok, client kirim bukti DP, staf verifikasi
select fn_konfirmasi_pesanan('MWR-261206-001');
select fn_kirim_pembayaran('MWR-261206-001', '0001', 'DP', 74500, 'BCA',
       'Pony Fan', 'MWR-261206-001/bukti-dp.jpg');
update pembayaran set status_verifikasi = 'TERVERIFIKASI'
 where kode_pembayaran = 'PAY-0003';
-- 3. Cek hasil: status pesanan dan tagihan
select kode_pesanan, progres, status_bayar, total, dibayar, sisa
  from fn_cek_pesanan('MWR-261206-001', '0001');
rollback;

-- UJI BR-22: client BLACKLIST tidak boleh memesan
begin;
insert into client (username_tiktok, nama_penerima, no_whatsapp,
                    status, alasan_blacklist)
values ('uji.blacklist', 'Uji Blacklist', '081200000002',
        'BLACKLIST', 'Data uji');
select fn_buat_pesanan('uji.blacklist', 'Uji Blacklist', '081200000002',
       null, null, '[{"kode":"MC-0001","qty":1}]');
rollback;

-- UJI BR-14: baris yang belum dibayar tidak boleh di-checkout
begin;
select fn_buat_pesanan('pony.fan01', 'Pony Fan', '081200000001', null, null,
       '[{"kode":"MC-0001","qty":1}]');      -- baris: MENUNGGU_KONFIRMASI
insert into checkout_toko (id_shipper) values (1);       -- 1 = CiG Logistics
update baris_pesanan
   set id_checkout = (select max(id_checkout) from checkout_toko)
 where id_pesanan = (select id_pesanan from pesanan
                      where kode_pesanan = 'MWR-261206-001');
rollback;

-- UJI BR-15: baris CiG tidak boleh masuk checkout shipper lain
begin;
insert into checkout_toko (id_shipper) values (2);       -- 2 = Celine
update baris_pesanan                                     -- baris CiG, SIAP_CHECKOUT
   set id_checkout = (select max(id_checkout) from checkout_toko)
 where id_pesanan = (select id_pesanan from pesanan
                      where kode_pesanan = 'MWR-261128-002');
rollback;

-- UJI BR-60: koreksi pembayaran terverifikasi hanya boleh oleh Owner
begin;
update staf set peran = 'CS' where id_staf = 4;          -- simulasi login CS
select set_config('request.jwt.claims', json_build_object(
       'sub', auth_user_id, 'role', 'authenticated')::text, true)
  from staf where id_staf = 4;
update pembayaran set status_verifikasi = 'DITOLAK'
 where kode_pembayaran = 'PAY-0001';                     -- sudah TERVERIFIKASI
rollback;
