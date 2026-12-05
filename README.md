# MawriCards Jastip

Basis data dan situs web jastip kartu MawriCards, Proyek Basis Data Kelompok 7.

| Folder | Isi |
|---|---|
| [`sql/`](sql/) | Skrip PostgreSQL (Supabase), skema **revisi** Desember 2026. Skrip Fase 3 lama di [`sql/fase3/`](sql/fase3/). |
| [`web/`](web/) | Situs CRUD statis (HTML + JavaScript + supabase-js) yang terhubung langsung ke Supabase. Menggantikan situs Apps Script dan Google Form. |

## Situs web

Alamat: **https://marimoria.github.io/MawriCards/** (di-deploy otomatis oleh GitHub Actions setiap push ke `main`).

| Halaman | Pengguna | Operasi | Objek database |
|---|---|---|---|
| Katalog | Publik | Read + pencarian/filter (MO-17) | `fn_katalog_publik_json` (materialized view `mv_katalog_publik`, disegarkan tiap 10 menit), `fn_promo_publik` |
| Keranjang & pesan | Publik | Create pesanan (TR-05) | `fn_buat_pesanan` |
| Cek pesanan | Publik (kode + 4 digit WA) | Read status & tagihan | `fn_cek_pesanan` |
| Bayar | Publik (kode + 4 digit WA) | Create pembayaran + unggah bukti (TR-09) | bucket `bukti-bayar`, `fn_kirim_pembayaran` |
| Staf | Login Supabase Auth | Create/Read/Update/Delete 29 tabel, 10 laporan view, aksi alur kerja, peta MO-01..42 | tabel `public`, RLS per peran |

Aksi alur kerja di area staf: konfirmasi stok (`fn_konfirmasi_pesanan`), verifikasi/tolak bukti bayar, isi checkout dengan baris SIAP_CHECKOUT, isi batch dan majukan status batch, isi pengiriman dengan pesanan lunas dan majukan status pengiriman, ubah status/kondisi baris. Aturan bisnis tetap dijaga trigger di database; pesan error `BR-xx` ditampilkan apa adanya.

Keamanan: browser hanya memakai kunci *publishable* (`web/config.js`). Pengunjung tanpa login tidak bisa membaca tabel apa pun selain katalog; semua akses lain lewat RLS dan fungsi `SECURITY DEFINER` yang memeriksa kode pesanan + 4 digit WhatsApp.

Penyiapan sekali:
1. GitHub: Settings → Pages → Source: **GitHub Actions**.
2. Supabase: Authentication → URL Configuration → Site URL `https://marimoria.github.io/MawriCards/` (agar tautan konfirmasi email kembali ke situs).
3. Buka situs → Staf → Daftar akun → konfirmasi email → masuk → **Jadikan saya Owner** (hanya berlaku bila belum ada staf). Staf lain ditambahkan Owner di menu Staf, lalu cukup mendaftar dengan email yang sama.
4. Isi nomor rekening BCA di `web/config.js` dan taruh gambar QRIS di `web/img/qris.png`.

Menjalankan lokal: `cd web && python3 -m http.server 8000`, lalu buka http://localhost:8000.

## Skrip SQL

Jalankan berurutan dari folder `sql/`:

| Skrip | Isi |
|---|---|
| `00_arsip_fase3.sql` | Memindahkan tabel, view, sequence, dan fungsi Fase 3 beserta datanya ke schema `arsip_fase3`. Tidak ada data yang dihapus. Hanya perlu bila tabel lama masih ada. |
| `01_schema.sql` | 31 tabel dengan PK, FK, UNIQUE, dan CHECK. |
| `02_indexes.sql` | Indeks FK dan kolom filter, termasuk indeks unik parsial untuk kode referral sekali pakai. |
| `03_functions_views.sql` | Fungsi `fn_param`, `fn_tarif`, `fn_kurs_shipper`, `fn_modal_estimasi`, `fn_ongkir_dari_berat`, `fn_harga_saran`, dan 11 view. |
| `04_triggers.sql` | Trigger aturan bisnis (`trg_<tabel>_brNN`), log audit, dan RPC `fn_buat_pesanan`, `fn_konfirmasi_pesanan`, `fn_batalkan_lewat_batas_dp`, `fn_cek_pesanan`. |
| `05_rls.sql` | Row Level Security per peran staf, client, dan pengunjung. |
| `06_seed.sql` | Data acuan: rarity, seri, karakter, shipper dan tarif, parameter, fee custom, event referral, harga pasar. |
| `07_import_katalog.sql` | Katalog Internal dashboard (3.104 listing, 1.838 produk, 11 toko) sebagai data lengkap. |
| `08_import_pesanan.sql` | Data operasional dari dashboard: client, akun Shopee, kode referral, 2 pesanan, item, pembayaran, promo. Data pribadi client disamarkan di repo ini; yang dijalankan di Supabase memakai data asli. |
| `09_hak_akses.sql` | GRANT untuk peran API (`anon`, `authenticated`, `service_role`) dan penutupan fungsi internal. |
| `10_bucket_cron.sql` | Bucket privat `bukti-bayar`, jadwal `pg_cron` pembatalan DP, perbaikan search_path. |
| `11_MO_queries.sql` | Satu query untuk setiap Management Objective MO-01 sampai MO-42. |
| `12_situs_web.sql` | Semua perubahan untuk situs (revisi 13-23): RPC publik dan staf, trigger kaskade `SECURITY DEFINER`, cache katalog, view seperti tab Google Sheets (Pesanan, Item, Beranda, Kode Referral), pesanan manual, kurs CNY live, dan email otomatis (Brevo). |
| `13_uji_pengujian.sql` | Bukti pengujian yang bisa dijalankan ulang di SQL Editor: `uji.alur_valid()` (alur pesanan benar diterima) dan `uji.aturan_ditolak()` (pelanggaran BR-22, BR-14, BR-15, BR-60 ditolak). Semua data uji di-rollback. |
| `13_uji_pengujian_skrip.sql` | Skrip uji biasa (BEGIN ... ROLLBACK) yang ditampilkan di slide pengujian: 1 alur valid + 4 pelanggaran (BR-22, BR-14, BR-15, BR-60). Bukan migrasi. |

Folder [`sql/alternatif/`](sql/alternatif/) berisi `07_import_katalog_http.sql`, cara lain menjalankan 07: mengambil CSV katalog langsung dari Google Sheets lewat ekstensi `http`. Cukup pilih salah satu.

### Sinkron dengan Supabase

Setiap perubahan database dicatat dua kali: sebagai migrasi di Supabase (Database > Migrations) dan di file repo ini, pada commit yang sama. Daftar di bawah memetakan setiap migrasi ke filenya, jadi isi Supabase selalu bisa dibangun ulang dari repo.

| Migrasi Supabase | File repo |
|---|---|
| `arsip_fase3` | `00_arsip_fase3.sql` |
| `revisi_01_schema` .. `revisi_06_seed` | `01_schema.sql` .. `06_seed.sql` |
| `ekstensi_http_impor`, `impor_katalog_dashboard` | `07_import_katalog.sql` (atau `alternatif/07_import_katalog_http.sql`) |
| `impor_pesanan_dashboard` | `08_import_pesanan.sql` (data pribadi disamarkan) |
| `revisi_09_kunci_fungsi` .. `revisi_11_hak_fungsi_peran` | `09_hak_akses.sql` |
| `revisi_12_bucket_cron` | `10_bucket_cron.sql` |
| `revisi_13_situs_web` .. `revisi_24_kunci_email_dashboard` | `12_situs_web.sql` (satu bagian per migrasi, diberi judul nama migrasinya) |
| `revisi_25_uji_pengujian` | `13_uji_pengujian.sql` (`SELECT * FROM uji.alur_valid();` dan `uji.aturan_ditolak();`) |

Cek cepat di SQL Editor: `select version, name from supabase_migrations.schema_migrations order by version;` harus berisi semua nama di tabel ini, tidak lebih.

## Konvensi

- Fungsi bantu dan RPC: `fn_<nama>`; fungsi trigger: `trg_<tabel>_brNN`; trigger: `brNN_<tabel>`.
- Indeks `idx_`, view `v_`, kebijakan RLS `katalog_<tabel>`, `<tabel>_kelola`, `<tabel>_baca_staf`, `<tabel>_milik_client`.
- Pesan error trigger diawali kode aturan bisnis, misalnya `BR-22:`.
