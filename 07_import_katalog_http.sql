-- 07_import_katalog_http.sql  —  alternatif 07: impor Katalog Internal langsung dari dashboard Google Sheets (CSV)
-- Butuh ekstensi http dan dashboard yang bisa dibuka lewat tautan. Ini cara yang dipakai saat impor 4 Des 2026.
-- Tabel bantu bersifat TEMP dan hilang sendiri di akhir sesi. Aman diulang: kode listing yang sudah ada dilewati.
CREATE EXTENSION IF NOT EXISTS http WITH SCHEMA extensions;
CREATE TEMP TABLE _stg_katalog (kode TEXT, nama TEXT, tipe TEXT, isi INT, rarity TEXT, lini TEXT, nomor INT, varian TEXT,
  no_kartu TEXT, karakter TEXT, toko TEXT, platform TEXT, tautan TEXT, rmb NUMERIC, harga_final NUMERIC, status TEXT, url TEXT, stok INT, kunci TEXT, id_produk INT);
CREATE TEMP TABLE _csv AS
SELECT content AS isi FROM extensions.http_get('https://docs.google.com/spreadsheets/d/13uXDdqrJ1119anZL-UzbZiVpUPTERZy7np6VALt5zXU/export?format=csv&gid=1941359650')
WHERE status = 200;
-- isi _stg_katalog dari CSV tab "Katalog Internal" (tabel _csv kolom isi). Kolom CSV A kosong, data mulai di B (c[2]).
WITH tok AS (
    SELECT m.ord, m.t[1] AS f, m.t[2] AS sep
    FROM _csv, regexp_matches(_csv.isi, '("(?:[^"]|"")*"|[^,\r\n]*)(,|\r\n|\n|$)', 'g') WITH ORDINALITY AS m(t, ord)
), ber AS (
    SELECT ord,
           CASE WHEN f LIKE '"%' THEN replace(substr(f, 2, length(f) - 2), '""', '"') ELSE f END AS f,
           coalesce(sum(CASE WHEN sep IN (E'\r\n', E'\n') THEN 1 ELSE 0 END)
                    OVER (ORDER BY ord ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING), 0) AS baris
    FROM tok
), rec AS (
    SELECT array_agg(f ORDER BY ord) AS c FROM ber GROUP BY baris
), baris AS (
    SELECT c[2] AS kode, trim(c[4]) AS nama, c[5] AS tipe, c[6] AS isi, c[7] AS kar, c[8] AS rar, c[9] AS seri,
           c[10] AS toko, c[11] AS plat, c[12] AS tautan, c[13] AS rmb, c[21] AS hfinal, c[25] AS status, c[27] AS url,
           c[29] AS varian, c[31] AS nok, c[33] AS kunci, c[39] AS stok
    FROM rec WHERE c[2] LIKE 'MC-%'
), urut AS (
    SELECT kunci, dense_rank() OVER (ORDER BY min(kode COLLATE "C")) AS id_produk FROM baris GROUP BY kunci
)
INSERT INTO _stg_katalog
SELECT b.kode,
       CASE WHEN b.nama = '' THEN 'Belum diisi (' || b.kode || ')' ELSE b.nama END,
       CASE WHEN b.tipe = 'Set' THEN 'SET' ELSE 'SATUAN' END,
       coalesce(nullif(b.isi, ''), '1')::int,
       nullif(b.rar, ''),
       nullif(CASE WHEN b.seri ~ ' [0-9]+$' THEN regexp_replace(b.seri, ' [0-9]+$', '') ELSE b.seri END, ''),
       substring(b.seri FROM ' ([0-9]+)$')::int,
       nullif(replace(upper(b.varian), 'INCLUDES HIDDEN', 'INCLUDES_HIDDEN'), ''),
       nullif(b.nok, ''),
       nullif(CASE WHEN trim(b.kar) = 'Belum diisi' THEN '' ELSE b.kar END, ''),
       nullif(b.toko, ''),
       nullif(upper(b.plat), ''),
       nullif(b.tautan, ''),
       nullif(trim(replace(replace(replace(replace(replace(b.rmb, '¥', ''), 'Rp', ''), '.', ''), ',', '.'), ' ', '')), '')::numeric,
       nullif(trim(replace(replace(replace(replace(replace(b.hfinal, '¥', ''), 'Rp', ''), '.', ''), ',', '.'), ' ', '')), '')::numeric,
       CASE WHEN b.status = 'Sold Out' THEN 'SOLD_OUT' ELSE 'TERSEDIA' END,
       CASE WHEN b.url LIKE 'http%' THEN b.url END,
       nullif(b.stok, '')::int,
       nullif(b.kunci, ''),
       u.id_produk
FROM baris b JOIN urut u ON u.kunci IS NOT DISTINCT FROM b.kunci;
DO $$ BEGIN IF (SELECT count(*) FROM _stg_katalog) < 3000 THEN RAISE EXCEPTION 'Impor katalog: data CSV kurang dari 3000 baris'; END IF; END $$;


INSERT INTO toko (nama_toko, platform) SELECT DISTINCT toko, platform FROM _stg_katalog ON CONFLICT DO NOTHING;
INSERT INTO karakter (nama_karakter)
SELECT DISTINCT trim(k) FROM _stg_katalog, unnest(string_to_array(karakter, ',')) k
WHERE trim(k) <> '' AND karakter <> 'Campuran (Set)' ON CONFLICT DO NOTHING;
INSERT INTO seri (lini, nomor) SELECT DISTINCT lini, nomor FROM _stg_katalog ON CONFLICT DO NOTHING;

-- satu produk per "Kunci Produk" (tipe|isi|rarity|varian|seri|karakter); id ditetapkan saat ekspor
CREATE TEMP TABLE _map AS
SELECT DISTINCT ON (id_produk) id_produk, nama, tipe, GREATEST(isi,1) AS isi, rarity, lini, nomor, varian, no_kartu, karakter
FROM _stg_katalog ORDER BY id_produk, kode;
INSERT INTO produk (id_produk, nama_produk, tipe, isi_set, id_rarity, id_seri, varian, no_kartu) OVERRIDING SYSTEM VALUE
SELECT m.id_produk, m.nama, m.tipe, CASE WHEN m.tipe='SET' THEN m.isi ELSE 1 END, r.id_rarity, s.id_seri, m.varian, m.no_kartu
FROM _map m JOIN rarity r ON r.kode_rarity = m.rarity
JOIN seri s ON s.lini = m.lini AND s.nomor IS NOT DISTINCT FROM m.nomor
ON CONFLICT DO NOTHING;
SELECT setval(pg_get_serial_sequence('produk','id_produk'), (SELECT max(id_produk) FROM produk));

INSERT INTO produk_karakter (id_produk, id_karakter)
SELECT DISTINCT m.id_produk, k.id_karakter FROM _map m CROSS JOIN LATERAL unnest(string_to_array(m.karakter, ',')) x
JOIN karakter k ON k.nama_karakter = trim(x) ON CONFLICT DO NOTHING;

INSERT INTO penawaran (kode_produk, id_produk, id_toko, id_shipper, tautan, harga_rmb, harga_final, status, tampil_publik, stok, url_gambar)
SELECT g.kode, m.id_produk, t.id_toko, sh.id_shipper, g.tautan, g.rmb, g.harga_final, g.status, true, g.stok, g.url
FROM _stg_katalog g JOIN produk m ON m.id_produk = g.id_produk
JOIN toko t ON t.nama_toko = g.toko AND t.platform = g.platform
JOIN shipper sh ON sh.nama_shipper = 'CiG Logistics'
ORDER BY g.kode
ON CONFLICT (kode_produk) DO NOTHING;

SELECT (SELECT count(*) FROM produk) AS produk, (SELECT count(*) FROM penawaran) AS penawaran, (SELECT count(*) FROM toko) AS toko;
