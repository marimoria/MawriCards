# SQL Scripts MawriCards

Skrip PostgreSQL (Supabase) untuk basis data jastip kartu MawriCards, Proyek Basis Data Kelompok 7.
Versi di folder utama adalah skema **revisi** (Desember 2026). Skrip Fase 3 lama disimpan di [`fase3/`](fase3/).

## Urutan menjalankan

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
| `07_import_katalog_http.sql` | Alternatif 07: mengambil CSV katalog langsung dari Google Sheets lewat ekstensi `http`. |
| `09_hak_akses.sql` | GRANT untuk peran API (`anon`, `authenticated`, `service_role`) dan penutupan fungsi internal. |
| `10_bucket_cron.sql` | Bucket privat `bukti-bayar`, jadwal `pg_cron` pembatalan DP, perbaikan search_path. |
| `11_MO_queries.sql` | Satu query untuk setiap Management Objective MO-01 sampai MO-42. |

Skrip 08 (impor pesanan, client, dan pembayaran asli) tidak disertakan karena berisi data pribadi client.

## Konvensi

- Fungsi bantu dan RPC: `fn_<nama>`; fungsi trigger: `trg_<tabel>_brNN`; trigger: `brNN_<tabel>`.
- Indeks `idx_`, view `v_`, kebijakan RLS `katalog_<tabel>`, `<tabel>_kelola`, `<tabel>_baca_staf`, `<tabel>_milik_client`.
- Pesan error trigger diawali kode aturan bisnis, misalnya `BR-22:`.
