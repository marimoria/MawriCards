// core.js — klien Supabase dan fungsi bantu tampilan yang dipakai semua halaman.
const C = window.MAWRI_CONFIG;
export const sb = window.supabase.createClient(C.supabaseUrl, C.supabaseKey, {
  auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true }
});

// ---------- bantu DOM ----------
export function h(tag, attrs = {}, ...kids) {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v === null || v === undefined || v === false) continue;
    if (k === 'class') el.className = v;
    else if (k === 'style' && typeof v === 'object') Object.assign(el.style, v);
    else if (k.startsWith('on') && typeof v === 'function') el.addEventListener(k.slice(2), v);
    else if (k === 'html') el.innerHTML = v;
    else if (v === true) el.setAttribute(k, '');
    else el.setAttribute(k, v);
  }
  for (const kid of kids.flat(Infinity)) {
    if (kid === null || kid === undefined || kid === false) continue;
    el.append(kid instanceof Node ? kid : document.createTextNode(String(kid)));
  }
  return el;
}
export const $ = (sel, root = document) => root.querySelector(sel);
export function ganti(el, ...kids) { el.replaceChildren(...kids.flat(Infinity).filter(k => k !== null && k !== undefined && k !== false)); return el; }
export function mount(...kids) { const app = ganti($('#app'), ...kids); window.scrollTo(0, 0); return app; }

export function rp(n) {
  if (n === null || n === undefined || n === '') return '-';
  return 'Rp' + Math.round(Number(n)).toLocaleString('id-ID');
}
export function tgl(v, jam = false) {
  if (!v) return '-';
  const d = new Date(v);
  if (isNaN(d)) return v;
  return d.toLocaleString('id-ID', jam
    ? { day: '2-digit', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit', timeZone: 'Asia/Jakarta' }
    : { day: '2-digit', month: 'short', year: 'numeric', timeZone: 'Asia/Jakarta' });
}
export function label(s) {
  const t = String(s ?? '');
  if (/^[A-Z]{2,5}$/.test(t)) return t;            // singkatan: DP, BCA, QRIS, CS, PD
  return t.replace(/_/g, ' ').toLowerCase().replace(/^\w/, c => c.toUpperCase()).replace(/\b(id|dp|cs|pd|qris|bca|co)\b/gi, m => m.toUpperCase()).replace(/\bchina\b/g, 'China').replace(/\bbatam\b/g, 'Batam');
}

const WARNA = {
  ok: ['TERVERIFIKASI', 'LUNAS', 'SELESAI', 'DITERIMA', 'AKTIF', 'TERSEDIA', 'AMAN', 'TIBA_DI_GUDANG_ID', 'SIAP', 'DIPAKAI', 'SUDAH_DIPAKAI', 'SIAP_CHECKOUT'],
  warn: ['MENUNGGU', 'MENUNGGU_KONFIRMASI', 'MENUNGGU_PEMBAYARAN', 'DP_KURANG', 'BELUM_BAYAR', 'MENGUMPULKAN', 'MENUNGGU_CHECKOUT_SHOPEE', 'BELUM_DICEK', 'BELUM_AKTIF', 'PERLU_REFUND'],
  bad: ['DITOLAK', 'DIBATALKAN', 'DIREFUND', 'BLACKLIST', 'SOLD_OUT', 'RUSAK', 'HILANG', 'DIBLOKIR', 'KEDALUWARSA', 'BATAL', 'HANGUS'],
  gray: ['ARSIP']
};
export function pill(s) {
  if (s === null || s === undefined || s === '') return '';
  if (s === true) return h('span', { class: 'pill ok' }, 'Ya');
  if (s === false) return h('span', { class: 'pill gray' }, 'Tidak');
  const cls = Object.keys(WARNA).find(k => WARNA[k].includes(s)) || '';
  return h('span', { class: 'pill ' + cls }, label(s));
}

let toastTimer;
export function toast(msg, err = false) {
  const t = $('#toast');
  t.textContent = msg; t.className = 'toast show' + (err ? ' err' : '');
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { t.className = 'toast' + (err ? ' err' : ''); }, err ? 6000 : 3000);
}
// Pesan error Postgres (termasuk kode aturan bisnis "BR-xx:") ditampilkan apa adanya
export function pesanError(e) {
  if (!e) return 'Terjadi kesalahan';
  const m = e.message || e.error_description || String(e);
  if (/row-level security/i.test(m)) return 'Akses ditolak: peran Anda tidak boleh mengubah data ini (RLS).';
  if (/violates check constraint/i.test(m)) return 'Data tidak memenuhi aturan (CHECK): ' + (m.match(/"([^"]+)"/g)?.pop() || m);
  if (/duplicate key/i.test(m)) return 'Data sudah ada (UNIQUE): ' + (e.details || m);
  if (/foreign key/i.test(m)) return 'Data masih dipakai atau rujukan tidak ada (FK): ' + (e.details || m);
  return m;
}
export function gagal(e) { console.error(e); toast(pesanError(e), true); }

export function modal(content, { wide = false } = {}) {
  const m = $('#modal'), box = $('#modalBox');
  box.className = 'modal-box' + (wide ? ' wide' : '');
  box.replaceChildren(content);
  m.classList.remove('hidden');
  const first = box.querySelector('input,select,textarea');
  if (first) setTimeout(() => first.focus(), 30);
}
export function tutupModal() { $('#modal').classList.add('hidden'); $('#modalBox').replaceChildren(); }
$('#modal').addEventListener('mousedown', e => { if (e.target.id === 'modal') tutupModal(); });
document.addEventListener('keydown', e => { if (e.key === 'Escape') tutupModal(); });

export function konfirmasi(teks, okLabel = 'Ya, lanjutkan', bahaya = false) {
  return new Promise(res => {
    const selesai = v => { tutupModal(); res(v); };
    modal(h('div', {},
      h('h2', {}, 'Konfirmasi'), h('p', {}, teks),
      h('div', { class: 'actions' },
        h('button', { class: 'btn ghost', onclick: () => selesai(false) }, 'Batal'),
        h('button', { class: 'btn' + (bahaya ? ' danger' : ''), onclick: () => selesai(true) }, okLabel))));
  });
}

// ---------- keranjang (localStorage) ----------
const KEY = 'mawri_keranjang';
export const keranjang = {
  ambil() { try { return JSON.parse(localStorage.getItem(KEY)) || { items: [], custom: [] }; } catch { return { items: [], custom: [] }; } },
  simpan(k) { localStorage.setItem(KEY, JSON.stringify(k)); hitungKeranjang(); },
  tambah(p) {
    const k = this.ambil();
    const ada = k.items.find(i => i.kode === p.kode_produk);
    if (ada) ada.qty += 1;
    else k.items.push({ kode: p.kode_produk, nama: p.nama_produk, harga: Number(p.harga_jual), harga_promo: p.harga_promo ? Number(p.harga_promo) : null, wajib_lunas: p.wajib_lunas, qty: 1 });
    this.simpan(k);
  },
  kosongkan() { this.simpan({ items: [], custom: [] }); }
};
export function hitungKeranjang() {
  const k = keranjang.ambil();
  $('#cartCount').textContent = k.items.reduce((a, i) => a + i.qty, 0) + k.custom.length;
}


export function params() {
  const q = location.hash.split('?')[1] || '';
  return Object.fromEntries(new URLSearchParams(q));
}
