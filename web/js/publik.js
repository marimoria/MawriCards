// publik.js — halaman untuk client tanpa login: katalog, keranjang & pemesanan, cek pesanan, kirim bukti bayar.
import { sb, h, mount, ganti, rp, tgl, pill, label, toast, gagal, pesanError, keranjang, hitungKeranjang } from './core.js';

const C = window.MAWRI_CONFIG;
const PER_HALAMAN = 48;
let cacheKatalog = null;     // { rows, promo: Map }
const filter = { q: '', rarity: '', lini: '', karakter: '', tipe: '', urut: 'nama', hal: 1 };

async function muatKatalog() {
  // daftar kartu di-cache 10 menit (sessionStorage); promo selalu diambil baru supaya sisa kuota tepat
  if (!cacheKatalog) {
    try {
      const c = JSON.parse(sessionStorage.getItem('mawri_katalog') || 'null');
      if (c && Date.now() - c.t < 10 * 60 * 1000) cacheKatalog = c.data;
    } catch { /* abaikan cache rusak */ }
  }
  const [kat, { data: promo, error: e2 }] = await Promise.all([
    cacheKatalog ? { data: null } : sb.rpc('fn_katalog_publik_json'), sb.rpc('fn_promo_publik')]);
  if (!cacheKatalog) {
    if (kat.error) throw kat.error;
    cacheKatalog = { rows: kat.data };
    try { sessionStorage.setItem('mawri_katalog', JSON.stringify({ t: Date.now(), data: cacheKatalog })); } catch { /* kuota penuh */ }
  }
  if (e2) console.warn(e2);
  const pm = new Map((promo || []).map(p => [p.kode_produk, p]));
  cacheKatalog.rows.forEach(r => { const p = pm.get(r.kode_produk); r.promo = p || null; r.harga_promo = p ? p.harga_promo : null; });
  cacheKatalog.promo = promo || [];
  return cacheKatalog;
}

const unik = (rows, f) => [...new Set(rows.flatMap(r => f(r)).filter(Boolean))].sort((a, b) => String(a).localeCompare(String(b), 'id', { numeric: true }));

// ================= KATALOG (MO-17) =================
export async function halamanKatalog() {
  const app = mount(h('h1', {}, 'Katalog Kartu'), h('p', { class: 'sub' }, 'Jastip kartu dari China. Harga sudah termasuk ongkir sampai gudang Indonesia. Memuat katalog…'));
  const { rows, promo } = await muatKatalog();
  const grid = h('div', { class: 'cards' });
  const pager = h('div', { class: 'pager' });
  const info = h('p', { class: 'sub' });

  const sel = (key, opsi, semua) => h('select', { onchange: e => { filter[key] = e.target.value; filter.hal = 1; gambar(); } },
    h('option', { value: '' }, semua), opsi.map(o => h('option', { value: o, selected: filter[key] === String(o) }, o)));
  const cari = h('input', { type: 'search', placeholder: 'Cari nama, karakter, kode MC…', value: filter.q });
  let t; cari.addEventListener('input', () => { clearTimeout(t); t = setTimeout(() => { filter.q = cari.value; filter.hal = 1; gambar(); }, 200); });

  const filters = h('div', { class: 'filters' }, cari,
    sel('rarity', unik(rows, r => [r.kode_rarity]), 'Semua rarity'),
    sel('lini', unik(rows, r => [r.lini]), 'Semua seri'),
    sel('karakter', unik(rows, r => (r.karakter || '').split(', ')), 'Semua karakter'),
    h('select', { onchange: e => { filter.urut = e.target.value; gambar(); } },
      [['nama', 'Urut: nama'], ['murah', 'Harga termurah'], ['mahal', 'Harga termahal'], ['promo', 'Promo dulu']]
        .map(([v, l]) => h('option', { value: v, selected: filter.urut === v }, l))));

  function gambar() {
    const q = filter.q.trim().toLowerCase();
    let list = rows.filter(r =>
      (!filter.rarity || r.kode_rarity === filter.rarity) &&
      (!filter.lini || r.lini === filter.lini) &&
      (!filter.karakter || (r.karakter || '').split(', ').includes(filter.karakter)) &&
      (!q || `${r.nama_produk} ${r.karakter || ''} ${r.kode_produk} ${r.lini} ${r.kode_rarity}`.toLowerCase().includes(q)));
    const harga = r => Number(r.harga_promo || r.harga_jual);
    if (filter.urut === 'murah') list.sort((a, b) => harga(a) - harga(b));
    else if (filter.urut === 'mahal') list.sort((a, b) => harga(b) - harga(a));
    else if (filter.urut === 'promo') list.sort((a, b) => (b.promo ? 1 : 0) - (a.promo ? 1 : 0));
    else list.sort((a, b) => a.nama_produk.localeCompare(b.nama_produk, 'id', { numeric: true }));
    const n = Math.max(1, Math.ceil(list.length / PER_HALAMAN));
    filter.hal = Math.min(filter.hal, n);
    info.textContent = `${list.length.toLocaleString('id-ID')} kartu tersedia. Harga sudah termasuk ongkir sampai gudang Indonesia; ongkir ke rumah dibayar lewat Shopee.`;
    grid.replaceChildren(...list.slice((filter.hal - 1) * PER_HALAMAN, filter.hal * PER_HALAMAN).map(kartu));
    pager.replaceChildren(
      h('button', { class: 'btn ghost small', disabled: filter.hal <= 1, onclick: () => { filter.hal--; gambar(); window.scrollTo(0, 0); } }, '‹ Sebelumnya'),
      h('span', { class: 'muted small' }, `Halaman ${filter.hal} / ${n}`),
      h('button', { class: 'btn ghost small', disabled: filter.hal >= n, onclick: () => { filter.hal++; gambar(); window.scrollTo(0, 0); } }, 'Berikutnya ›'));
  }
  // banner promo (seperti katalog web Apps Script): nama promo, batas waktu, jumlah kartu promo
  const grupPromo = {};
  (promo || []).forEach(p => { (grupPromo[p.nama_promo] = grupPromo[p.nama_promo] || { selesai: p.selesai, n: 0 }).n++; });
  const banner = Object.entries(grupPromo).map(([nama, g]) => h('div', { class: 'notice promo-banner' },
    h('b', {}, '🔥 ' + nama), ` · harga promo untuk ${g.n} kartu sampai ${tgl(g.selesai, true)} WIB, selama kuota masih ada. `,
    h('a', { href: '#', onclick: e => { e.preventDefault(); filter.urut = 'promo'; filter.hal = 1; halamanKatalog(); } }, 'Lihat kartu promo')));
  ganti(app, h('h1', {}, 'Katalog Kartu'), banner, info, filters, grid, pager);
  gambar();
}

function kartu(r) {
  const img = h('div', { class: 'img', style: r.url_gambar ? { backgroundImage: `url("${r.url_gambar}")` } : {} },
    r.url_gambar ? '' : '🃏',
    h('span', { class: 'tag' }, r.promo ? h('span', { class: 'pill promo' }, 'Promo') : null));
  return h('div', { class: 'pcard' }, img,
    h('div', { class: 'body' },
      h('div', { class: 'name' }, r.nama_produk),
      h('div', { class: 'meta' }, `${r.kode_produk} · ${r.kode_rarity} · ${r.lini}${r.nomor_seri ? ' ' + r.nomor_seri : ''}`),
      h('div', { class: 'meta' }, r.tipe === 'SET' ? `Set isi ${r.isi_set}` : 'Satuan', r.wajib_lunas ? ' · wajib lunas' : ' · bisa DP',
        r.sisa_stok !== null ? ` · sisa ${r.sisa_stok}` : ''),
      h('div', { class: 'price' }, r.promo ? [h('s', {}, rp(r.harga_jual)), rp(r.harga_promo)] : rp(r.harga_jual)),
      r.promo ? h('div', { class: 'meta promo-sisa' }, `Sisa kuota promo: ${r.promo.sisa}`, r.promo.boleh_dp ? ' · boleh DP' : '') : null,
      h('button', { class: 'btn small', onclick: () => { keranjang.tambah(r); toast(`${r.kode_produk} masuk keranjang`); } }, '+ Keranjang')));
}

// ================= KERANJANG & PESAN (TR-05) =================
export async function halamanPesan() {
  const isiTabel = h('tbody');
  const total = h('div', { class: 'summary' });

  function gambarItem() {
    const kk = keranjang.ambil();
    isiTabel.replaceChildren(
      ...kk.items.map((it, i) => h('tr', {},
        h('td', {}, h('b', {}, it.kode), h('div', { class: 'small muted' }, it.nama), it.wajib_lunas ? pill('WAJIB_LUNAS') : null),
        h('td', { class: 'num' }, it.harga_promo ? [h('s', { class: 'muted small' }, rp(it.harga)), ' ', rp(it.harga_promo)] : rp(it.harga)),
        h('td', {}, h('input', { type: 'number', min: 1, class: 'qty', value: it.qty, onchange: e => { kk.items[i].qty = Math.max(1, +e.target.value || 1); keranjang.simpan(kk); gambarItem(); } })),
        h('td', { class: 'num' }, rp((it.harga_promo || it.harga) * it.qty)),
        h('td', { class: 'act' }, h('button', { class: 'btn danger small', onclick: () => { kk.items.splice(i, 1); keranjang.simpan(kk); gambarItem(); } }, 'Hapus')))),
      ...kk.custom.map((c, i) => h('tr', {},
        h('td', {}, h('b', {}, 'Custom CO'), h('div', { class: 'small muted' }, h('a', { href: c.link, target: '_blank', rel: 'noopener' }, c.link.slice(0, 60)))),
        h('td', { class: 'num' }, `¥${c.rmb}`),
        h('td', {}, c.qty),
        h('td', { class: 'num muted small' }, 'dihitung saat konfirmasi'),
        h('td', { class: 'act' }, h('button', { class: 'btn danger small', onclick: () => { kk.custom.splice(i, 1); keranjang.simpan(kk); gambarItem(); } }, 'Hapus')))));
    if (!kk.items.length && !kk.custom.length) isiTabel.append(h('tr', {}, h('td', { colspan: 5, class: 'muted' }, 'Keranjang kosong. Pilih kartu di ', h('a', { href: '#/katalog' }, 'Katalog'), '.')));
    const sub = kk.items.reduce((a, i) => a + (i.harga_promo || i.harga) * i.qty, 0);
    total.replaceChildren(h('span', {}, 'Estimasi subtotal katalog: ', rp(sub)));
  }

  // custom CO (BR-24): link toko pilihan client + harga RMB
  const cLink = h('input', { type: 'url', placeholder: 'https://… (Xianyu / Pinduoduo / Taobao)' });
  const cRmb = h('input', { type: 'number', min: 0.01, step: 0.01, placeholder: 'Harga ¥', class: 'w-rmb' });
  const cQty = h('input', { type: 'number', min: 1, value: 1, class: 'qty' });
  const tambahCustom = () => {
    if (!/^https?:\/\//.test(cLink.value) || !(+cRmb.value > 0)) return toast('Isi link (https://) dan harga RMB', true);
    const kk = keranjang.ambil(); kk.custom.push({ link: cLink.value.trim(), rmb: +cRmb.value, qty: Math.max(1, +cQty.value || 1) });
    keranjang.simpan(kk); cLink.value = ''; cRmb.value = ''; cQty.value = 1; gambarItem();
  };

  const f = {};
  const inp = (key, lbl, attrs = {}, hint = '') => h('div', {},
    h('label', {}, lbl, attrs.required ? h('span', { class: 'req' }, ' *') : '', hint ? h('span', { class: 'hint' }, ' ' + hint) : ''),
    f[key] = h('input', attrs));
  const simpanDiri = JSON.parse(localStorage.getItem('mawri_diri') || '{}');
  const form = h('form', { class: 'card' },
    h('h2', {}, 'Data pemesan'),
    h('div', { class: 'grid2' },
      inp('user', 'Username TikTok', { required: true, placeholder: 'tanpa @', value: simpanDiri.user || '' }),
      inp('nama', 'Nama penerima', { required: true, value: simpanDiri.nama || '' }),
      inp('wa', 'No. WhatsApp', { required: true, placeholder: '08…', inputmode: 'numeric', value: simpanDiri.wa || '' }),
      inp('email', 'Email', { type: 'email', value: simpanDiri.email || '' }, '(opsional, untuk notifikasi)'),
      inp('shopee', 'Username Shopee', { value: simpanDiri.shopee || '' }, '(untuk checkout ongkir)'),
      inp('ref', 'Kode referral teman', { placeholder: 'opsional' })),
    h('label', { class: 'row' }, f.voucher = h('input', { type: 'checkbox' }), h('span', {}, 'Pakai voucher referral saya bila ada (tidak bisa digabung dengan kode teman atau promo)')),
    h('label', {}, 'Catatan'), f.catatan = h('textarea', { placeholder: 'opsional' }),
    h('div', { class: 'notice' }, 'Setelah pesanan dikirim, admin mengecek stok dulu. Pembayaran DP baru dilakukan setelah pesanan dikonfirmasi; batas bayar DP 24 jam sejak konfirmasi. Kartu SC, SP, SE, dan Hidden wajib lunas.'),
    h('div', { class: 'row' }, h('button', { class: 'btn', type: 'submit' }, 'Kirim pesanan')));

  form.addEventListener('submit', async e => {
    e.preventDefault();
    const kk = keranjang.ambil();
    if (!kk.items.length && !kk.custom.length) return toast('Keranjang masih kosong', true);
    const wa = f.wa.value.replace(/\D/g, '').replace(/^62/, '0');
    if (!/^08\d{7,13}$/.test(wa)) return toast('Nomor WhatsApp harus diawali 08 dan 9-15 digit', true);
    const btn = form.querySelector('button[type=submit]'); btn.disabled = true; btn.textContent = 'Mengirim…';
    const { data, error } = await sb.rpc('fn_buat_pesanan', {
      p_username: f.user.value, p_nama: f.nama.value, p_wa: wa, p_email: f.email.value || null, p_shopee: f.shopee.value || null,
      p_items: kk.items.map(i => ({ kode: i.kode, qty: i.qty })), p_custom: kk.custom,
      p_kode_ref: f.ref.value || null, p_pakai_voucher: f.voucher.checked, p_catatan: f.catatan.value || null, p_sumber: 'WEB'
    });
    btn.disabled = false; btn.textContent = 'Kirim pesanan';
    if (error) return gagal(error);
    localStorage.setItem('mawri_diri', JSON.stringify({ user: f.user.value, nama: f.nama.value, wa, email: f.email.value, shopee: f.shopee.value }));
    keranjang.kosongkan();
    cacheKatalog = null; sessionStorage.removeItem('mawri_katalog');
    mount(h('div', { class: 'card' },
      h('h1', {}, 'Pesanan terkirim 🎉'),
      h('p', {}, 'Kode pesanan Anda: ', h('b', { style: { fontSize: '1.3rem' } }, data)),
      h('p', { class: 'muted' }, 'Simpan kode ini. Admin akan mengecek stok lalu mengonfirmasi pesanan. Cek status kapan saja dengan kode pesanan dan 4 digit terakhir WhatsApp.'),
      h('a', { class: 'btn', href: `#/cek?kode=${data}&wa=${wa.slice(-4)}` }, 'Cek status pesanan')));
  });

  mount(h('h1', {}, 'Keranjang & Pemesanan'), h('p', { class: 'sub' }, 'Periksa kartu yang dipilih, tambahkan custom CO bila perlu, lalu isi data pemesan.'),
    h('div', { class: 'tbl-wrap' }, h('table', {}, h('thead', {}, h('tr', {}, h('th', {}, 'Item'), h('th', { class: 'num' }, 'Harga'), h('th', {}, 'Qty'), h('th', { class: 'num' }, 'Subtotal'), h('th', {}))), isiTabel)),
    total,
    h('div', { class: 'card' }, h('h2', {}, 'Custom CO (toko pilihan sendiri)'),
      h('p', { class: 'small muted' }, 'Tempel link produk dari toko China pilihan Anda. Harga dihitung admin saat konfirmasi (fee custom 10-20% menurut total RMB). Custom CO tidak mendapat garansi refund.'),
      h('div', { class: 'row' }, h('div', { class: 'grow' }, cLink), cRmb, cQty, h('button', { class: 'btn soft', type: 'button', onclick: tambahCustom }, '+ Tambah'))),
    form);
  gambarItem();
  hitungKeranjang();
}

// ================= CEK PESANAN (Read publik) =================
const TAHAP = ['MENUNGGU_KONFIRMASI', 'MENUNGGU_PEMBAYARAN', 'SIAP_CHECKOUT', 'SUDAH_CHECKOUT', 'DI_GUDANG_CHINA', 'DALAM_PENERBANGAN',
  'TIBA_DI_BATAM', 'BATAM_KE_GUDANG_ID', 'TIBA_DI_GUDANG_ID', 'DIKEMAS', 'DIKIRIM', 'SELESAI'];

export async function halamanCek(_, q) {
  const kode = h('input', { placeholder: 'MWR-261204-001', value: q.kode || '', style: { textTransform: 'uppercase' }, required: true });
  const wa4 = h('input', { placeholder: '4 digit terakhir WhatsApp', maxlength: 4, inputmode: 'numeric', value: q.wa || '', required: true });
  const hasil = h('div');
  const form = h('form', { class: 'card' }, h('div', { class: 'grid3' },
    h('div', {}, h('label', {}, 'Kode pesanan'), kode), h('div', {}, h('label', {}, '4 digit terakhir WhatsApp'), wa4),
    h('div', {}, h('label', { html: '&nbsp;' }), h('button', { class: 'btn', type: 'submit' }, 'Cek status'))));
  form.addEventListener('submit', async e => { e.preventDefault(); await tampil(); });
  async function tampil() {
    ganti(hasil, h('div', { class: 'loading' }, 'Mencari…'));
    const { data, error } = await sb.rpc('fn_cek_pesanan', { p_kode: kode.value.trim(), p_wa4: wa4.value.trim() });
    if (error) return ganti(hasil, h('div', { class: 'notice bad' }, pesanError(error)));
    if (!data?.length) return ganti(hasil, h('div', { class: 'notice warn' }, 'Pesanan tidak ditemukan. Periksa kode pesanan dan 4 digit WhatsApp.'));
    const p = data[0];
    const idx = TAHAP.indexOf(p.progres);
    const bisaBayar = p.progres !== 'MENUNGGU_KONFIRMASI' && p.progres !== 'DIBATALKAN' && Number(p.sisa) > 0;
    ganti(hasil, h('div', { class: 'card' },
      h('div', { class: 'row' }, h('h2', { style: { margin: 0 } }, p.kode_pesanan), pill(p.progres), pill(p.status_bayar)),
      h('div', { class: 'steps' }, TAHAP.map((s, i) => h('span', { class: i < idx ? 'done' : i === idx ? 'now' : '' }, label(s)))),
      h('div', { class: 'stats' },
        stat('Total tagihan', rp(p.total)), stat('Sudah dibayar', rp(p.dibayar)), stat('Sisa tagihan', rp(p.sisa)),
        stat('DP minimum', p.progres === 'MENUNGGU_KONFIRMASI' ? 'menunggu konfirmasi' : rp(p.dp_minimum)),
        stat('Batas bayar DP', tgl(p.batas_bayar_dp, true)), stat('Batas pelunasan', tgl(p.batas_pelunasan))),
      h('div', { class: 'tbl-wrap' }, h('table', {},
        h('thead', {}, h('tr', {}, ['Produk', 'Qty', 'Harga', 'Status', 'Kondisi'].map(t => h('th', {}, t)))),
        h('tbody', {}, (p.item || []).map(it => h('tr', {},
          h('td', {}, it.produk), h('td', {}, it.qty), h('td', { class: 'num' }, rp(it.harga)), h('td', {}, pill(it.status)),
          h('td', {}, pill(it.kondisi), it.foto ? [' ', h('a', { href: it.foto, target: '_blank', rel: 'noopener' }, 'foto')] : '')))))),
      p.progres === 'MENUNGGU_KONFIRMASI' ? h('div', { class: 'notice' }, 'Admin sedang mengecek stok. Pembayaran dibuka setelah pesanan dikonfirmasi.') : null,
      bisaBayar ? h('div', { class: 'row', style: { marginTop: '1rem' } },
        h('a', { class: 'btn', href: `#/bayar?kode=${p.kode_pesanan}&wa=${wa4.value.trim()}&jenis=${p.status_bayar === 'BELUM_BAYAR' || p.status_bayar === 'DP_KURANG' ? 'DP' : 'PELUNASAN'}&nominal=${p.status_bayar === 'BELUM_BAYAR' ? p.dp_minimum : p.sisa}` }, 'Kirim bukti pembayaran')) : null));
  }
  mount(h('h1', {}, 'Cek Pesanan'), h('p', { class: 'sub' }, 'Lihat progres pesanan dan tagihan tanpa login.'), form, hasil);
  if (q.kode && q.wa) tampil();
}
const stat = (k, v) => h('div', { class: 'stat' }, h('div', { class: 'k' }, k), h('div', { class: 'v' }, v));

// ================= BAYAR (TR-09, pengganti Google Form pembayaran) =================
export async function halamanBayar(_, q) {
  const f = {};
  const field = (lbl, el, hint) => h('div', {}, h('label', {}, lbl, h('span', { class: 'req' }, ' *'), hint ? h('span', { class: 'hint' }, ' ' + hint) : ''), el);
  const form = h('form', { class: 'card' },
    h('div', { class: 'grid2' },
      field('Kode pesanan', f.kode = h('input', { required: true, value: q.kode || '', placeholder: 'MWR-…', style: { textTransform: 'uppercase' } })),
      field('4 digit terakhir WhatsApp', f.wa4 = h('input', { required: true, maxlength: 4, inputmode: 'numeric', value: q.wa || '' })),
      field('Jenis pembayaran', f.jenis = h('select', {}, ['DP', 'PELUNASAN', 'DENDA'].map(j => h('option', { value: j, selected: q.jenis === j }, label(j))))),
      field('Nominal (Rp)', f.nominal = h('input', { type: 'number', min: 1, required: true, value: q.nominal ? Math.round(q.nominal) : '' })),
      field('Metode', f.metode = h('select', {}, h('option', { value: 'BCA' }, 'Transfer BCA'), h('option', { value: 'QRIS' }, 'QRIS'))),
      field('Nama pengirim', f.nama = h('input', { required: true }), '(nama di rekening / e-wallet)')),
    field('Bukti transfer', f.file = h('input', { type: 'file', accept: 'image/*,application/pdf', required: true }), '(gambar atau PDF, maks 5 MB)'),
    h('div', { class: 'row', style: { marginTop: '1rem' } }, h('button', { class: 'btn', type: 'submit' }, 'Kirim bukti pembayaran')));

  form.addEventListener('submit', async e => {
    e.preventDefault();
    const file = f.file.files[0];
    if (!file) return toast('Pilih file bukti transfer', true);
    if (file.size > 5 * 1024 * 1024) return toast('File terlalu besar (maks 5 MB)', true);
    const kode = f.kode.value.trim().toUpperCase();
    const btn = form.querySelector('button[type=submit]'); btn.disabled = true; btn.textContent = 'Mengunggah…';
    try {
      const ext = (file.name.split('.').pop() || 'jpg').toLowerCase().replace(/[^a-z0-9]/g, '');
      const path = `${kode}/${Date.now()}-${Math.random().toString(36).slice(2, 8)}.${ext}`;
      const up = await sb.storage.from(C.bucketBukti).upload(path, file, { contentType: file.type, upsert: false });
      if (up.error) throw up.error;
      const { data, error } = await sb.rpc('fn_kirim_pembayaran', {
        p_kode: kode, p_wa4: f.wa4.value.trim(), p_jenis: f.jenis.value, p_nominal: +f.nominal.value,
        p_metode: f.metode.value, p_nama: f.nama.value, p_bukti: path });
      if (error) throw error;
      mount(h('div', { class: 'card' }, h('h1', {}, 'Bukti pembayaran terkirim'),
        h('p', {}, 'Kode pembayaran: ', h('b', {}, data)),
        h('p', { class: 'muted' }, 'Admin akan memverifikasi pembayaran Anda. Status pesanan berubah setelah pembayaran terverifikasi.'),
        h('a', { class: 'btn', href: `#/cek?kode=${kode}&wa=${f.wa4.value.trim()}` }, 'Kembali ke status pesanan')));
    } catch (err) { gagal(err); btn.disabled = false; btn.textContent = 'Kirim bukti pembayaran'; }
  });

  const bca = C.pembayaran?.bca || {};
  mount(h('h1', {}, 'Kirim Bukti Pembayaran'),
    h('p', { class: 'sub' }, 'Bayar DP atau pelunasan lalu unggah bukti transfernya di sini. Pembayaran hanya bisa untuk pesanan yang sudah dikonfirmasi.'),
    h('div', { class: 'grid2' },
      h('div', { class: 'card' }, h('h2', { style: { marginTop: 0 } }, 'Transfer BCA'),
        !bca.nomor || /^ISI/.test(bca.nomor) ? h('p', { class: 'muted' }, 'Nomor rekening belum diisi (web/config.js).')
          : h('p', {}, h('b', { style: { fontSize: '1.2rem' } }, bca.nomor), h('br'), 'a.n. ', bca.atasNama || '-')),
      h('div', { class: 'card' }, h('h2', { style: { marginTop: 0 } }, 'QRIS'),
        C.pembayaran?.qrisGambar ? h('img', { class: 'qris', src: C.pembayaran.qrisGambar, alt: 'QRIS MawriCards', onerror: e => { e.target.replaceWith(h('p', { class: 'muted' }, 'Gambar QRIS belum dipasang.')); } }) : null)),
    form);
}
