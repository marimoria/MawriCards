// admin.js — area staf (Supabase Auth): dashboard, antrian kerja, CRUD semua tabel, aksi alur kerja, laporan, peta MO.
import { sb, h, mount, ganti, rp, tgl, pill, label, toast, gagal, pesanError, modal, tutupModal, konfirmasi } from './core.js';
import { TABEL, LAPORAN, TAB_STAF, PETA_MO, ENUM } from './skema.js';
import { pesanPromoGrup, pesanReferral, pesanKonfirmasi, pesanPelunasan, pesanTerimaBayar, pesanKirim, bukaPesan, dataPesan, nomorWa } from './wa.js';

const C = window.MAWRI_CONFIG;
const PER = 50;
let sesi = null;     // { user, peran, nama }

// ======================= AUTENTIKASI =======================
async function cekSesi() {
  const { data: { session } } = await sb.auth.getSession();
  if (!session) { sesi = null; return null; }
  if (sesi?.user?.id === session.user.id && sesi.peran) return sesi;
  const { data: peran, error } = await sb.rpc('fn_tautkan_staf');
  if (error) throw error;
  let nama = session.user.email;
  if (peran) {
    const { data } = await sb.from('staf').select('nama_staf').eq('auth_user_id', session.user.id).maybeSingle();
    nama = data?.nama_staf || nama;
  }
  sesi = { user: session.user, peran, nama };
  return sesi;
}
sb.auth.onAuthStateChange((ev) => { if (ev === 'SIGNED_OUT') sesi = null; });

function layarLogin() {
  const email = h('input', { type: 'email', required: true, autocomplete: 'email' });
  const pass = h('input', { type: 'password', required: true, minlength: 6, autocomplete: 'current-password' });
  const pesan = h('div');
  const masuk = async (daftar) => {
    if (!email.value || pass.value.length < 6) return toast('Isi email dan kata sandi (min 6 karakter)', true);
    const fn = daftar
      ? sb.auth.signUp({ email: email.value, password: pass.value, options: { emailRedirectTo: location.href.split('#')[0] + '#/staf' } })
      : sb.auth.signInWithPassword({ email: email.value, password: pass.value });
    const { data, error } = await fn;
    if (error) return pesan.replaceChildren(h('div', { class: 'notice bad' }, pesanError(error)));
    if (daftar && !data.session) return pesan.replaceChildren(h('div', { class: 'notice ok' }, 'Akun dibuat. Buka email Anda dan klik tautan konfirmasi, lalu masuk di sini.'));
    halamanStaf([]);
  };
  const form = h('form', { class: 'card', style: { maxWidth: '420px', margin: '2rem auto' } },
    h('h1', {}, 'Masuk staf'), h('p', { class: 'sub' }, 'Khusus Owner, CS, Procurement, dan PD MawriCards.'),
    h('label', {}, 'Email'), email, h('label', {}, 'Kata sandi'), pass,
    h('div', { class: 'row', style: { marginTop: '1rem' } },
      h('button', { class: 'btn', type: 'submit' }, 'Masuk'),
      h('button', { class: 'btn ghost', type: 'button', onclick: () => masuk(true) }, 'Daftar akun baru')),
    pesan);
  form.addEventListener('submit', e => { e.preventDefault(); masuk(false); });
  mount(form);
}

function layarBelumStaf() {
  const nama = h('input', { placeholder: 'Nama Anda', required: true });
  mount(h('div', { class: 'card', style: { maxWidth: '520px', margin: '2rem auto' } },
    h('h1', {}, 'Akun belum terdaftar sebagai staf'),
    h('p', {}, `Anda masuk sebagai ${sesi.user.email}. Minta Owner menambahkan email ini di menu Staf, lalu muat ulang halaman.`),
    h('h3', {}, 'Penyiapan pertama'),
    h('p', { class: 'small muted' }, 'Bila belum ada staf sama sekali, akun pertama yang mengklaim menjadi OWNER.'),
    nama,
    h('div', { class: 'row', style: { marginTop: '.75rem' } },
      h('button', { class: 'btn', onclick: async () => {
        const { error } = await sb.rpc('fn_klaim_owner', { p_nama: nama.value || sesi.user.email });
        if (error) return gagal(error);
        sesi = null; toast('Anda sekarang OWNER'); halamanStaf([]);
      } }, 'Jadikan saya Owner'),
      h('button', { class: 'btn ghost', onclick: keluar }, 'Keluar'))));
}
async function keluar() { await sb.auth.signOut(); sesi = null; location.hash = '#/staf'; halamanStaf([]); }

// ======================= LAYOUT =======================
// Seperti Google Sheets: satu baris tab utama mengikuti alur kerja, lalu sub-tab untuk tabel pendukung tab itu.
// Rute: #/staf/<id tab> (sub-tab pertama) atau #/staf/<rute sub-tab> (mis. #/staf/t/refund). Rute lama tetap jalan.
function cariTab(rute) {
  const byId = TAB_STAF.find(([id]) => id === rute);
  if (byId) return [byId, byId[2][0][0]];
  const t = TAB_STAF.find(([, , subs]) => subs.some(([r]) => r === rute));
  return t ? [t, rute] : [TAB_STAF[0], 'dashboard'];
}
async function lencanaTab(el) {        // angka kecil di tab: pekerjaan yang menunggu
  const [d, k] = await Promise.all([
    sb.from('v_dashboard').select('pembayaran_belum_dicek,kartu_siap_checkout,pesanan_siap_kirim').maybeSingle(),
    sb.from('v_pesanan_tagihan').select('id_pesanan', { count: 'exact', head: true }).eq('progres_pesanan', 'MENUNGGU_KONFIRMASI')
  ]);
  const n = { pesanan: k.count, pembayaran: d.data?.pembayaran_belum_dicek, item: d.data?.kartu_siap_checkout, pengiriman: d.data?.pesanan_siap_kirim };
  for (const [id, v] of Object.entries(n)) {
    const a = el.querySelector(`[data-tab="${id}"]`);
    if (a && Number(v) > 0) a.append(h('span', { class: 'badge' }, v));
  }
}
export async function halamanStaf(sisa = []) {
  document.querySelector('main')?.classList.add('lebar');
  mount(h('div', { class: 'loading' }, 'Memeriksa sesi…'));
  const s = await cekSesi();
  if (!s) return layarLogin();
  if (!s.peran) return layarBelumStaf();
  const [[idTab, , subs], rute] = cariTab(sisa.join('/') || 'beranda');
  const isi = h('div', { class: 'staf-isi' });
  const tabs = h('nav', { class: 'sheet-tabs' }, TAB_STAF.map(([id, l, sb2]) =>
    h('a', { href: '#/staf/' + id, 'data-tab': id, class: id === idTab ? 'active' : '' }, l)));
  mount(h('div', { class: 'staf' },
    h('div', { class: 'staf-atas' }, tabs),
    h('div', { class: 'sub-baris' },
      h('nav', { class: 'sub-tabs' }, subs.map(([r, l]) => h('a', { href: '#/staf/' + r, class: r === rute ? 'active' : '' }, l))),
      h('div', { class: 'who small' }, h('b', {}, s.nama), ' ', pill(s.peran), ' ', h('a', { href: '#/staf', onclick: e => { e.preventDefault(); keluar(); } }, 'keluar'))),
    isi));
  lencanaTab(tabs).catch(() => {});
  tabs.querySelector('.active')?.scrollIntoView({ inline: 'center', block: 'nearest' });
  const [jenis, kunci] = rute.split('/');
  if (jenis === 't' && TABEL[kunci]) return layarTabel(isi, kunci);
  if (jenis === 'l' && LAPORAN[kunci]) return layarLaporan(isi, kunci);
  if (jenis === 'antrian') return layarAntrian(isi);
  if (jenis === 'mo') return layarMO(isi);
  if (jenis === 'email') return layarEmail(isi);
  return layarDashboard(isi);
}

// ======================= FORMAT NILAI =======================
function tampil(t, v) {
  if (v === null || v === undefined || v === '') return h('span', { class: 'muted' }, '-');
  switch (t) {
    case 'uang': return rp(v);
    case 'angka': return Number(v).toLocaleString('id-ID', { maximumFractionDigits: 4 });
    case 'int': return String(v);
    case 'bool': return pill(!!v);
    case 'enum': return pill(v);
    case 'tgl': return tgl(v);
    case 'waktu': return tgl(v, true);
    case 'url': return h('a', { href: v, target: '_blank', rel: 'noopener' }, 'buka');
    case 'gambar': return h('a', { href: v, target: '_blank', rel: 'noopener' }, h('img', { src: v, loading: 'lazy', alt: '', class: 'thumb' }));
    case 'json': return h('code', { class: 'small' }, JSON.stringify(v).slice(0, 80));
    default: return String(v);
  }
}
const kelasNum = t => ['uang', 'angka', 'int'].includes(t) ? 'num' : '';

// ======================= RUJUKAN FK =======================
const cacheRef = {};
async function ambilRef(col) {
  const key = col.ref + ':' + col.refKey;
  if (!cacheRef[key]) {
    cacheRef[key] = (async () => {
      const sel = col.sel || `${col.refKey},${col.refLabel}`;
      const { data, error } = await sb.from(col.ref).select(sel).order(col.refLabel).limit(1000);
      if (error) throw error;
      return data.map(r => ({ v: r[col.refKey], l: col.labelFn ? col.labelFn(r) : r[col.refLabel] }));
    })();
  }
  return cacheRef[key];
}
function bersihkanCacheRef(tabel) { Object.keys(cacheRef).forEach(k => { if (k.startsWith(tabel + ':')) delete cacheRef[k]; }); }

function inputFK(col, nilai) {
  if (!col.cari) {
    const s = h('select', {}, h('option', { value: '' }, '-'));
    ambilRef(col).then(list => list.forEach(o => s.append(h('option', { value: o.v, selected: String(o.v) === String(nilai ?? '') }, o.l)))).catch(gagal);
    s.ambil = () => s.value === '' ? null : (typeof nilai === 'string' || col.refKey === 'username_shopee' ? s.value : Number(s.value));
    return s;
  }
  // autocomplete untuk tabel besar (produk, penawaran, client, pesanan)
  const dl = h('datalist', { id: 'dl_' + col.k + '_' + Math.random().toString(36).slice(2, 7) });
  const inp = h('input', { list: dl.id, placeholder: 'ketik untuk mencari…' });
  let val = nilai ?? null;
  const tulis = (l, v) => { inp.value = l === null ? '' : `${l} · #${v}`; };
  if (val !== null && val !== '') {
    sb.from(col.ref).select(`${col.refKey},${col.refLabel}`).eq(col.refKey, val).maybeSingle().then(({ data }) => tulis(data?.[col.refLabel] ?? val, val));
  }
  let t;
  inp.addEventListener('input', () => {
    const m = inp.value.match(/#(\S+)$/);
    if (m) { val = m[1]; return; }
    val = null;
    clearTimeout(t);
    t = setTimeout(async () => {
      const q = inp.value.replace(/[,()*%]/g, ' ').trim();
      if (!q) return;
      const { data } = await sb.from(col.ref).select(`${col.refKey},${col.refLabel}`).ilike(col.refLabel, `%${q}%`).limit(25);
      dl.replaceChildren(...(data || []).map(r => h('option', { value: `${r[col.refLabel]} · #${r[col.refKey]}` })));
    }, 250);
  });
  const wrap = h('div', {}, inp, dl);
  wrap.ambil = () => {
    if (val === null || val === '') return inp.value.trim() ? undefined : null;
    return /^\d+$/.test(String(val)) && col.refKey !== 'username_shopee' ? Number(val) : val;
  };
  return wrap;
}

// ======================= FORM =======================
function lokalDT(v) {
  if (!v) return '';
  const d = new Date(v); if (isNaN(d)) return '';
  const p = n => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}T${p(d.getHours())}:${p(d.getMinutes())}`;
}
function inputKolom(col, nilai, baru) {
  const v = nilai ?? (baru ? (col.defNow ? new Date().toISOString() : col.defToday ? new Date().toISOString().slice(0, 10) : col.def) : null);
  let el;
  switch (col.t) {
    case 'bool': el = h('input', { type: 'checkbox', checked: !!v }); el.ambil = () => el.checked; break;
    case 'enum': el = h('select', {}, col.req ? null : h('option', { value: '' }, '-'), col.opsi.map(o => h('option', { value: o, selected: o === v }, label(o))));
      el.ambil = () => el.value || null; break;
    case 'fk': el = inputFK(col, v); break;
    case 'panjang': el = h('textarea', {}, v ?? ''); el.ambil = () => el.value.trim() || null; break;
    case 'int': case 'angka': case 'uang':
      el = h('input', { type: 'number', step: col.t === 'int' ? 1 : 'any', value: v ?? '' });
      el.ambil = () => el.value === '' ? null : Number(el.value); break;
    case 'tgl': el = h('input', { type: 'date', value: v ? String(v).slice(0, 10) : '' }); el.ambil = () => el.value || null; break;
    case 'waktu': el = h('input', { type: 'datetime-local', value: lokalDT(v) }); el.ambil = () => el.value ? new Date(el.value).toISOString() : null; break;
    case 'json': el = h('textarea', {}, v ? JSON.stringify(v, null, 1) : ''); el.ambil = () => el.value ? JSON.parse(el.value) : null; break;
    default:
      el = h('input', { type: col.t === 'url' ? 'url' : 'text', value: v ?? '', placeholder: col.ph || '' });
      el.ambil = () => { const s = el.value.trim(); return s ? (col.upper ? s.toUpperCase() : s) : null; };
  }
  return el;
}

async function formTabel(kunci, baris, prefill = {}, sesudah) {
  const spec = TABEL[kunci];
  const baru = !baris;
  const data = baris || prefill;
  const kontrol = {};
  const fields = spec.kolom.filter(col => !(col.ro && baru)).map(col => {
    const kunciPk = spec.pk.includes(col.k);
    const el = inputKolom(col, data[col.k], baru);
    if (col.ro || (!baru && kunciPk)) { (el.querySelector?.('input,select') || el).disabled = true; if (el.disabled !== undefined) el.disabled = true; }
    kontrol[col.k] = el;
    return h('div', {}, h('label', {}, col.l, col.req ? h('span', { class: 'req' }, ' *') : ''), el);
  });
  const form = h('form', {},
    h('h2', { style: { marginTop: 0 } }, (baru ? 'Tambah ' : 'Ubah ') + spec.judul.toLowerCase()),
    h('div', { class: 'grid2' }, fields),
    h('div', { class: 'actions' }, h('button', { class: 'btn ghost', type: 'button', onclick: tutupModal }, 'Batal'), h('button', { class: 'btn', type: 'submit' }, 'Simpan')));
  form.addEventListener('submit', async e => {
    e.preventDefault();
    const obj = {};
    try {
      for (const col of spec.kolom) {
        if (col.ro) continue;
        if (!baru && spec.pk.includes(col.k)) continue;
        const v = kontrol[col.k].ambil();
        if (v === undefined) throw new Error(`${col.l}: pilih dari daftar saran`);
        if (col.req && (v === null || v === '')) throw new Error(`${col.l} wajib diisi`);
        if (baru && v === null) continue;           // biarkan DEFAULT database
        obj[col.k] = v;
      }
    } catch (err) { return toast(err.message, true); }
    let q = sb.from(kunci);
    if (baru) q = q.insert(obj);
    else { q = q.update(obj); spec.pk.forEach(k => { q = q.eq(k, baris[k]); }); }
    const { data: hasil, error } = await q.select();
    if (error) return gagal(error);
    if (!hasil?.length) return toast('Tidak ada baris yang tersimpan (cek hak akses peran Anda).', true);
    bersihkanCacheRef(kunci);
    tutupModal(); toast('Tersimpan'); sesudah?.(hasil[0]);
  });
  modal(form, { wide: spec.kolom.length > 8 });
}

async function hapusBaris(kunci, baris, sesudah) {
  const spec = TABEL[kunci];
  const ket = spec.pk.map(k => `${k} = ${baris[k]}`).join(', ');
  if (!await konfirmasi(`Hapus ${spec.judul.toLowerCase()} (${ket})? Tindakan ini tidak bisa dibatalkan.`, 'Hapus', true)) return;
  let q = sb.from(kunci).delete();
  spec.pk.forEach(k => { q = q.eq(k, baris[k]); });
  const { data, error } = await q.select();
  if (error) return gagal(error);
  if (!data?.length) return toast('Tidak terhapus (cek hak akses peran Anda).', true);
  bersihkanCacheRef(kunci);
  toast('Terhapus'); sesudah?.();
}

// ======================= LAYAR TABEL (CRUD) =======================
async function layarTabel(isi, kunci) {
  const spec = TABEL[kunci];
  const st = { hal: 0, q: '', f: {} };
  const sumber = spec.baca || kunci;
  const kolomList = spec.listKolom
    ? spec.listKolom.map(([k, l, t = 'teks', fmt]) => ({ k, l, t, fmt }))
    : spec.kolom.filter(c => c.list);
  const fkList = spec.baca ? [] : kolomList.filter(c => c.t === 'fk' && c.refLabel !== c.refKey && !c.noEmbed);
  const select = ['*', ...fkList.map(c => `_${c.k}:${c.ref}!${c.k}(${c.sel || c.refLabel})`)].join(',');

  const tbody = h('tbody'), info = h('span', { class: 'muted small' }), pager = h('div', { class: 'row' });
  const cari = h('input', { type: 'search', placeholder: 'Cari…', title: 'Cari di: ' + (spec.cari || []).join(', ') });
  let tm; cari.addEventListener('input', () => { clearTimeout(tm); tm = setTimeout(() => { st.q = cari.value; st.hal = 0; muat(); }, 300); });
  const filterEl = (spec.filter || []).map(f => {
    const opsi = spec.filterOpsi?.[f] || spec.kolom.find(c => c.k === f)?.opsi || [];
    return h('select', { onchange: e => { st.f[f] = e.target.value; st.hal = 0; muat(); } },
      h('option', { value: '' }, 'Semua ' + label(f).toLowerCase()), opsi.map(o => h('option', { value: o }, label(o))));
  });

  async function muat() {
    tbody.replaceChildren(h('tr', {}, h('td', { colspan: kolomList.length + 1, class: 'muted' }, 'Memuat…')));
    let q = sb.from(sumber).select(spec.baca ? '*' : select, { count: 'exact' });
    if (st.q && spec.cari) {
      const t = st.q.replace(/[,()*%]/g, ' ').trim();
      if (t) q = q.or(spec.cari.map(c => `${c}.ilike.*${t}*`).join(','));
    }
    for (const [k, v] of Object.entries(st.f)) if (v) q = q.eq(k, v);
    q = q.order(spec.urut, { ascending: !spec.desc, nullsFirst: false }).range(st.hal * PER, st.hal * PER + PER - 1);
    const { data, error, count } = await q;
    if (error) { tbody.replaceChildren(h('tr', {}, h('td', { colspan: kolomList.length + 1 }, h('div', { class: 'notice bad' }, pesanError(error))))); return; }
    tbody.replaceChildren(...data.map(r => h('tr', {},
      kolomList.map(c => {
        let v = r[c.k];
        if (c.t === 'fk' && r['_' + c.k]) { const ref = r['_' + c.k]; v = c.labelFn ? c.labelFn(ref) : ref[c.refLabel]; return h('td', {}, v ?? '-'); }
        return h('td', { class: kelasNum(c.t) }, c.fmt ? c.fmt(v, r) : tampil(c.t === 'fk' ? 'teks' : c.t, v));
      }),
      h('td', { class: 'act' }, aksiBaris(kunci, r, muat)))));
    if (!data.length) tbody.append(h('tr', {}, h('td', { colspan: kolomList.length + 1, class: 'muted' }, 'Belum ada data.')));
    const n = Math.max(1, Math.ceil((count || 0) / PER));
    info.textContent = `${(count || 0).toLocaleString('id-ID')} baris`;
    pager.replaceChildren(
      h('button', { class: 'btn ghost small', disabled: st.hal <= 0, onclick: () => { st.hal--; muat(); } }, '‹'),
      h('span', { class: 'small muted' }, `${st.hal + 1} / ${n}`),
      h('button', { class: 'btn ghost small', disabled: st.hal >= n - 1, onclick: () => { st.hal++; muat(); } }, '›'));
  }

  ganti(isi, 
    h('div', { class: 'mo' }, spec.mo), h('h1', {}, spec.judul),
    spec.info ? h('p', { class: 'sub' }, spec.info) : null,
    h('div', { class: 'toolbar' }, spec.cari ? cari : null, filterEl, h('span', { class: 'spacer' }), info, pager,
      kunci === 'penawaran' ? h('button', { class: 'btn soft', title: 'Katalog publik diperbarui otomatis tiap 10 menit', onclick: async e => {
        e.target.disabled = true;
        const { data, error } = await sb.rpc('fn_segarkan_katalog');
        e.target.disabled = false;
        if (error) return gagal(error);
        toast(`Katalog publik diperbarui (${data} kartu)`);
      } }, 'Segarkan katalog') : null,
      h('button', { class: 'btn', onclick: async () => {
        let isiAwal = {};
        if (kunci === 'pesanan') return formPesananManual(muat);
        if (spec.prefillBaru === 'kode_acak') {
          const { data, error } = await sb.rpc('fn_kode_referral_acak');
          if (error) return gagal(error);
          isiAwal = { kode: data };
        }
        formTabel(kunci, null, isiAwal, muat);
      } }, '+ Tambah')),
    h('div', { class: 'tbl-wrap' }, h('table', {},
      h('thead', {}, h('tr', {}, kolomList.map(c => h('th', { class: kelasNum(c.t) }, c.l)), h('th', {}))), tbody)));
  muat();
}

async function bukaEdit(kunci, r, sesudah) {
  const spec = TABEL[kunci];
  let row = r;
  if (spec.baca) {                       // daftar dari view: ambil baris asli tabel
    let q = sb.from(kunci).select('*');
    spec.pk.forEach(k => { q = q.eq(k, r[k]); });
    const { data, error } = await q.single();
    if (error) return gagal(error);
    row = data;
  }
  formTabel(kunci, row, {}, sesudah);
}

function aksiBaris(kunci, r, muat) {
  const spec = TABEL[kunci];
  const tombol = [];
  if (spec.detail === 'pesanan') tombol.push(h('button', { class: 'btn soft small', onclick: () => detailPesanan(r.id_pesanan, muat) }, 'Detail'));
  if (spec.aksi === 'pembayaran') tombol.push(...aksiPembayaran(r, muat));
  if (spec.aksi === 'checkout') tombol.push(h('button', { class: 'btn soft small', onclick: () => isiCheckout(r, muat) }, 'Isi baris'));
  if (spec.aksi === 'batch') tombol.push(...aksiBatch(r, muat));
  if (spec.aksi === 'pengiriman') tombol.push(...aksiPengiriman(r, muat));
  if (spec.aksi === 'promo') tombol.push(h('button', { class: 'btn ok small', onclick: () => teksPromoGrup(r) }, 'Teks grup WA'));
  if (spec.aksi === 'referral') tombol.push(h('button', { class: 'btn ok small', onclick: () => kirimKodeReferral(r) }, 'Kirim WA'));
  tombol.push(h('button', { class: 'btn ghost small', onclick: () => bukaEdit(kunci, r, muat) }, 'Ubah'));
  tombol.push(h('button', { class: 'btn danger small', onclick: () => hapusBaris(kunci, r, muat) }, 'Hapus'));
  return tombol;
}

async function teksPromoGrup(pr) {
  const { data: sisa, error } = await sb.from('v_promo_sisa').select('*').eq('id_promo', pr.id_promo).eq('aktif', true).order('kode_produk');
  if (error) return gagal(error);
  if (!sisa.length) return toast('Belum ada kartu promo yang aktif untuk promo ini', true);
  const { data: pw, error: e2 } = await sb.from('v_penawaran_harga').select('id_penawaran, kode_produk, nama_produk, harga_jual, status_akhir').in('id_penawaran', sisa.map(x => x.id_penawaran));
  if (e2) return gagal(e2);
  const info = new Map(pw.map(x => [x.id_penawaran, x]));
  bukaPesan(`Update promo untuk grup WA · ${pr.nama_promo}`, pesanPromoGrup(pr, sisa.map(x => ({ ...x, ...info.get(x.id_penawaran) }))), '');
}

async function kirimKodeReferral(r) {
  const sekarang = new Date().toISOString();
  const { data, error } = await sb.from('event_referral').select('*').lte('mulai', sekarang).gte('selesai', sekarang).order('mulai', { ascending: false }).limit(1);
  if (error) return gagal(error);
  bukaPesan(`Kode referral · ${r.kode}`, pesanReferral(r, data?.[0]), r.no_whatsapp);
}

// ======================= AKSI ALUR KERJA =======================
async function lihatBukti(path) {
  if (!path) return toast('Tidak ada bukti', true);
  let url = path;
  if (!/^https?:\/\//.test(path)) {
    const { data, error } = await sb.storage.from(C.bucketBukti).createSignedUrl(path, 600);
    if (error) return gagal(error);
    url = data.signedUrl;
  }
  modal(h('div', {}, h('h2', { style: { marginTop: 0 } }, 'Bukti pembayaran'),
    /\.pdf($|\?)/i.test(path) ? h('a', { class: 'btn', href: url, target: '_blank', rel: 'noopener' }, 'Buka PDF') : h('img', { class: 'bukti', src: url, alt: 'Bukti transfer' }),
    h('div', { class: 'actions' }, h('a', { class: 'btn ghost', href: url, target: '_blank', rel: 'noopener' }, 'Buka di tab baru'), h('button', { class: 'btn', onclick: tutupModal }, 'Tutup'))), { wide: true });
}
async function verifikasi(r, status, muat) {
  const catatan = status === 'DITOLAK' ? prompt('Alasan penolakan (opsional):') : null;
  const { error } = await sb.from('pembayaran').update({ status_verifikasi: status, ...(catatan ? { catatan } : {}) }).eq('id_pembayaran', r.id_pembayaran);
  if (error) return gagal(error);
  toast(status === 'TERVERIFIKASI' ? 'Pembayaran terverifikasi (BR-32: baris otomatis SIAP_CHECKOUT bila DP cukup)' : 'Pembayaran ditolak');
  await muat?.();
  if (status === 'TERVERIFIKASI') {
    const d = await dataPesan(r.id_pesanan);
    if (d) bukaPesan('Tanda terima untuk ' + d.p.username_tiktok, pesanTerimaBayar(d.p, r), d.p.no_whatsapp);
  }
}
function aksiPembayaran(r, muat) {
  const t = [h('button', { class: 'btn soft small', onclick: () => lihatBukti(r.url_bukti) }, 'Bukti')];
  if (r.status_verifikasi === 'MENUNGGU') {
    t.push(h('button', { class: 'btn ok small', onclick: () => verifikasi(r, 'TERVERIFIKASI', muat) }, 'Verifikasi'));
    t.push(h('button', { class: 'btn danger small', onclick: () => verifikasi(r, 'DITOLAK', muat) }, 'Tolak'));
  }
  return t;
}

let idCiG = null;
async function shipperCiG() {
  if (idCiG) return idCiG;
  const { data } = await sb.from('shipper').select('id_shipper').eq('nama_shipper', 'CiG Logistics').maybeSingle();
  return (idCiG = data?.id_shipper);
}
async function pilihBaris(judul, keterangan, baris, onSimpan) {
  const cek = baris.map(() => h('input', { type: 'checkbox', checked: true }));
  modal(h('div', {}, h('h2', { style: { marginTop: 0 } }, judul), h('p', { class: 'small muted' }, keterangan),
    baris.length ? h('div', { class: 'tbl-wrap' }, h('table', {},
      h('thead', {}, h('tr', {}, h('th', {}), h('th', {}, 'Pesanan'), h('th', {}, 'No'), h('th', {}, 'Item'), h('th', {}, 'Toko'), h('th', {}, 'Qty'), h('th', {}, 'Status'))),
      h('tbody', {}, baris.map((b, i) => h('tr', {}, h('td', {}, cek[i]), h('td', {}, b.pesanan?.kode_pesanan), h('td', {}, b.no_baris),
        h('td', {}, b.penawaran?.kode_produk || 'Custom CO'), h('td', {}, b.penawaran?.toko?.nama_toko || '-'), h('td', {}, b.qty), h('td', {}, pill(b.status)))))))
      : h('div', { class: 'notice' }, 'Tidak ada baris yang memenuhi syarat.'),
    h('div', { class: 'actions' }, h('button', { class: 'btn ghost', onclick: tutupModal }, 'Batal'),
      baris.length ? h('button', { class: 'btn', onclick: async () => {
        const dipilih = baris.filter((_, i) => cek[i].checked);
        let ok = 0;
        for (const b of dipilih) {
          const { error } = await onSimpan(b);
          if (error) { gagal(error); break; }
          ok++;
        }
        tutupModal(); toast(`${ok} baris diperbarui`);
      } }, 'Simpan') : null)), { wide: true });
}
const SEL_BARIS = 'id_pesanan,no_baris,qty,status,id_batch,id_checkout,tautan_custom,pesanan(kode_pesanan),penawaran(kode_produk,id_shipper,toko(nama_toko))';
async function isiCheckout(ck, muat) {
  const cig = await shipperCiG();
  const { data, error } = await sb.from('baris_pesanan').select(SEL_BARIS).eq('status', 'SIAP_CHECKOUT').order('id_pesanan');
  if (error) return gagal(error);
  const cocok = data.filter(b => (b.penawaran?.id_shipper ?? cig) === ck.id_shipper);
  pilihBaris(`Isi checkout #${ck.id_checkout}`, 'Baris SIAP_CHECKOUT dengan shipper yang sama. Status berubah otomatis menjadi SUDAH_CHECKOUT (BR-14, BR-15).', cocok,
    b => sb.from('baris_pesanan').update({ id_checkout: ck.id_checkout }).eq('id_pesanan', b.id_pesanan).eq('no_baris', b.no_baris)).then(() => muat());
}
function aksiBatch(bt, muat) {
  const t = [];
  if (bt.status === 'MENGUMPULKAN') t.push(h('button', { class: 'btn soft small', onclick: async () => {
    const cig = await shipperCiG();
    const { data, error } = await sb.from('baris_pesanan').select(SEL_BARIS).eq('status', 'SUDAH_CHECKOUT').is('id_batch', null).order('id_pesanan');
    if (error) return gagal(error);
    pilihBaris(`Isi batch ${bt.kode_batch}`, 'Baris yang sudah di-checkout dan belum masuk batch, shipper sama (BR-16, BR-18). Status menjadi DI_GUDANG_CHINA.',
      data.filter(b => (b.penawaran?.id_shipper ?? cig) === bt.id_shipper),
      b => sb.from('baris_pesanan').update({ id_batch: bt.id_batch }).eq('id_pesanan', b.id_pesanan).eq('no_baris', b.no_baris));
  } }, 'Isi baris'));
  const i = ENUM.stBatch.indexOf(bt.status);
  if (i >= 0 && i < ENUM.stBatch.length - 1) {
    const next = ENUM.stBatch[i + 1];
    t.push(h('button', { class: 'btn ok small', onclick: async () => {
      if (!await konfirmasi(`Majukan batch ${bt.kode_batch} ke ${label(next)}? Semua baris di batch ikut maju.`)) return;
      const { error } = await sb.from('batch').update({ status: next }).eq('id_batch', bt.id_batch);
      if (error) return gagal(error);
      toast('Status batch diperbarui'); muat();
    } }, '→ ' + label(next)));
  }
  return t;
}
function aksiPengiriman(pg, muat) {
  const t = [];
  if (pg.status === 'MENUNGGU_CHECKOUT_SHOPEE') t.push(h('button', { class: 'btn soft small', onclick: async () => {
    const { data, error } = await sb.from('v_pesanan_tagihan').select('id_pesanan,kode_pesanan,total_tagihan,status_bayar,progres_pesanan')
      .eq('id_client', pg.id_client).eq('status_bayar', 'LUNAS').eq('progres_pesanan', 'TIBA_DI_GUDANG_ID');
    if (error) return gagal(error);
    const ids = data.map(d => d.id_pesanan);
    const { data: ps } = ids.length ? await sb.from('pesanan').select('id_pesanan,id_pengiriman').in('id_pesanan', ids) : { data: [] };
    const bebas = data.filter(d => !ps.find(p => p.id_pesanan === d.id_pesanan)?.id_pengiriman);
    const cek = bebas.map(() => h('input', { type: 'checkbox', checked: true }));
    modal(h('div', {}, h('h2', { style: { marginTop: 0 } }, `Isi pengiriman #${pg.id_pengiriman}`),
      h('p', { class: 'small muted' }, 'Pesanan client ini yang sudah LUNAS dan semua barangnya tiba di gudang Indonesia (BR-42, BR-43).'),
      bebas.length ? h('div', { class: 'tbl-wrap' }, h('table', {}, h('tbody', {}, bebas.map((d, i) => h('tr', {}, h('td', {}, cek[i]), h('td', {}, d.kode_pesanan), h('td', { class: 'num' }, rp(d.total_tagihan)), h('td', {}, pill(d.status_bayar)))))))
        : h('div', { class: 'notice' }, 'Belum ada pesanan yang siap dikirim untuk client ini.'),
      h('div', { class: 'actions' }, h('button', { class: 'btn ghost', onclick: tutupModal }, 'Batal'),
        bebas.length ? h('button', { class: 'btn', onclick: async () => {
          for (const [i, d] of bebas.entries()) {
            if (!cek[i].checked) continue;
            const { error: e2 } = await sb.from('pesanan').update({ id_pengiriman: pg.id_pengiriman }).eq('id_pesanan', d.id_pesanan);
            if (e2) return gagal(e2);
          }
          tutupModal(); toast('Pesanan dimasukkan ke pengiriman'); muat();
        } }, 'Simpan') : null)));
  } }, 'Isi pesanan'));
  const i = ENUM.stKirim.indexOf(pg.status);
  if (i >= 0 && i < ENUM.stKirim.length - 1) {
    const next = ENUM.stKirim[i + 1];
    t.push(h('button', { class: 'btn ok small', onclick: async () => {
      if (!await konfirmasi(`Majukan pengiriman #${pg.id_pengiriman} ke ${label(next)}?` + (next === 'DIKEMAS' ? ' Pastikan No. pesanan Shopee dan jenis kemasan sudah diisi.' : next === 'DIKIRIM' ? ' Pastikan resi sudah diisi.' : ''))) return;
      const { error } = await sb.from('pengiriman').update({ status: next }).eq('id_pengiriman', pg.id_pengiriman);
      if (error) return gagal(error);
      toast('Status pengiriman diperbarui'); muat();
    } }, '→ ' + label(next)));
  }
  return t;
}

// ---------- detail pesanan ----------
function tombolPesan(judul, idPesanan, muatLuar, buat) {
  return h('button', { class: 'btn soft small', onclick: async () => {
    const d = await dataPesan(idPesanan);
    if (d) bukaPesan(judul + ' · ' + d.p.kode_pesanan, buat(d), d.p.no_whatsapp, () => detailPesanan(idPesanan, muatLuar));
  } }, judul);
}
async function detailPesanan(idPesanan, muatLuar) {
  const [p, t, b, pb] = await Promise.all([
    sb.from('pesanan').select('*, client(username_tiktok,nama_penerima,no_whatsapp,email,status)').eq('id_pesanan', idPesanan).single(),
    sb.from('v_pesanan_tagihan').select('*').eq('id_pesanan', idPesanan).maybeSingle(),
    sb.from('baris_pesanan').select('*, penawaran(kode_produk, tautan, produk(nama_produk))').eq('id_pesanan', idPesanan).order('no_baris'),
    sb.from('pembayaran').select('*').eq('id_pesanan', idPesanan).order('waktu_kirim')
  ]);
  const err = p.error || t.error || b.error;
  if (err) return gagal(err);
  const ps = p.data, tg = t.data || {}, cl = ps.client || {};
  const muatUlang = () => { muatLuar?.(); return detailPesanan(idPesanan, muatLuar); };

  const barisRow = r => {
    const selStatus = h('select', {}, ENUM.stBaris.map(s => h('option', { value: s, selected: s === r.status }, label(s))));
    const selKondisi = h('select', {}, ENUM.kondisi.map(s => h('option', { value: s, selected: s === r.kondisi }, label(s))));
    return h('tr', {},
      h('td', {}, r.no_baris),
      h('td', {}, r.penawaran ? [h('b', {}, r.penawaran.kode_produk), h('div', { class: 'small muted' }, r.penawaran.produk?.nama_produk)]
        : [h('b', {}, 'Custom CO'), h('div', { class: 'small' }, h('a', { href: r.tautan_custom, target: '_blank', rel: 'noopener' }, `¥${r.harga_rmb_custom}`))]),
      h('td', {}, r.qty), h('td', { class: 'num' }, rp(r.harga_satuan)), h('td', {}, selStatus), h('td', {}, selKondisi),
      h('td', { class: 'act' }, h('button', { class: 'btn small', onclick: async () => {
        const upd = {};
        if (selStatus.value !== r.status) upd.status = selStatus.value;
        if (selKondisi.value !== r.kondisi) upd.kondisi = selKondisi.value;
        if (!Object.keys(upd).length) return;
        // kondisi disimpan dulu agar BR-41 terpenuhi saat status maju ke DIKEMAS
        if (upd.kondisi) { const { error } = await sb.from('baris_pesanan').update({ kondisi: upd.kondisi }).eq('id_pesanan', r.id_pesanan).eq('no_baris', r.no_baris); if (error) return gagal(error); }
        if (upd.status) { const { error } = await sb.from('baris_pesanan').update({ status: upd.status }).eq('id_pesanan', r.id_pesanan).eq('no_baris', r.no_baris); if (error) return gagal(error); }
        toast('Baris diperbarui'); muatUlang();
      } }, 'Simpan'),
        h('button', { class: 'btn ghost small', onclick: () => formTabel('baris_pesanan', r, {}, muatUlang) }, 'Ubah')));
  };

  modal(h('div', {},
    h('div', { class: 'row' }, h('h2', { style: { margin: 0 } }, ps.kode_pesanan), pill(tg.progres_pesanan), pill(tg.status_bayar), h('span', { class: 'spacer grow' }),
      !ps.dikonfirmasi_pada ? h('button', { class: 'btn ok', onclick: async () => {
        if (!await konfirmasi(`Konfirmasi stok pesanan ${ps.kode_pesanan}? Batalkan dulu baris yang stoknya habis. Harga custom dan diskon referral dihitung, batas bayar DP 24 jam dimulai.`)) return detailPesanan(idPesanan, muatLuar);
        const { error } = await sb.rpc('fn_konfirmasi_pesanan', { p_kode: ps.kode_pesanan });
        if (error) return gagal(error);
        toast('Pesanan dikonfirmasi'); muatLuar?.();
        const d = await dataPesan(idPesanan);
        if (d) bukaPesan('Pesan konfirmasi untuk ' + d.p.username_tiktok, pesanKonfirmasi(d.p, d.items), d.p.no_whatsapp, () => detailPesanan(idPesanan, muatLuar));
      } }, 'Konfirmasi stok (TR-08)') : null),
    h('div', { class: 'grid3', style: { marginTop: '.75rem' } },
      h('div', {}, h('div', { class: 'small muted' }, 'Client'), h('b', {}, '@' + cl.username_tiktok), ' ', pill(cl.status), h('div', { class: 'small' }, `${cl.nama_penerima} · ${cl.no_whatsapp}`)),
      h('div', {}, h('div', { class: 'small muted' }, 'Waktu'), tgl(ps.waktu_pesan, true), h('div', { class: 'small' }, 'Sumber: ' + ps.sumber)),
      h('div', {}, h('div', { class: 'small muted' }, 'Batas bayar DP'), tgl(ps.batas_bayar_dp, true), h('div', { class: 'small' }, 'Batas lunas: ' + tgl(tg.batas_pelunasan)))),
    h('div', { class: 'stats', style: { marginTop: '.75rem' } },
      [['Subtotal', tg.subtotal], ['Diskon referral', ps.diskon_referral], ['Denda', tg.denda], ['Total', tg.total_tagihan], ['DP minimum', tg.dp_minimum], ['Dibayar', tg.dibayar], ['Sisa', tg.sisa_tagihan], ['Laba est.', tg.laba_estimasi]]
        .map(([k, v]) => h('div', { class: 'stat' }, h('div', { class: 'k' }, k), h('div', { class: 'v' }, rp(v))))),
    ps.catatan ? h('div', { class: 'notice' }, 'Catatan: ' + ps.catatan) : null,
    h('div', { class: 'row', style: { marginTop: '.75rem' } }, h('b', { class: 'small' }, 'Pesan WhatsApp:'),
      h('a', { class: 'btn ghost small', href: `https://wa.me/${nomorWa(cl.no_whatsapp)}`, target: '_blank', rel: 'noopener' }, 'Chat'),
      ps.dikonfirmasi_pada ? tombolPesan('Konfirmasi & link bayar', idPesanan, muatLuar, d => pesanKonfirmasi(d.p, d.items)) : null,
      ps.tiba_gudang_pada && Number(tg.sisa_tagihan) > 0 ? tombolPesan('Tagihan pelunasan', idPesanan, muatLuar, d => pesanPelunasan(d.p)) : null,
      ps.id_pengiriman || (tg.status_bayar === 'LUNAS' && tg.progres_pesanan === 'TIBA_DI_GUDANG_ID') ? tombolPesan('Siap kirim / Shopee', idPesanan, muatLuar, d => pesanKirim(d.p)) : null,
      !ps.dikonfirmasi_pada ? h('span', { class: 'small muted' }, 'Pesan konfirmasi muncul setelah stok dikonfirmasi.') : null),
    h('div', { class: 'row' }, h('h3', {}, 'Baris pesanan'), h('button', { class: 'btn soft small', onclick: () => formTabel('baris_pesanan', null, { id_pesanan: idPesanan }, muatUlang) }, '+ Tambah baris'),
      h('span', { class: 'spacer grow' }), ubahStatusSemua(idPesanan, ps.kode_pesanan, muatUlang)),
    h('div', { class: 'tbl-wrap' }, h('table', {}, h('thead', {}, h('tr', {}, ['No', 'Item', 'Qty', 'Harga', 'Status', 'Kondisi', ''].map(x => h('th', {}, x)))), h('tbody', {}, b.data.map(barisRow)))),
    h('h3', {}, 'Pembayaran'),
    pb.error ? h('div', { class: 'notice warn' }, 'Peran Anda tidak dapat melihat pembayaran (BR-54).') :
      h('div', { class: 'tbl-wrap' }, h('table', {}, h('thead', {}, h('tr', {}, ['Kode', 'Jenis', 'Nominal', 'Metode', 'Pengirim', 'Waktu', 'Status', ''].map(x => h('th', {}, x)))),
        h('tbody', {}, pb.data.length ? pb.data.map(x => h('tr', {}, h('td', {}, x.kode_pembayaran), h('td', {}, x.jenis), h('td', { class: 'num' }, rp(x.nominal)), h('td', {}, x.metode),
          h('td', {}, x.nama_pengirim), h('td', {}, tgl(x.waktu_kirim, true)), h('td', {}, pill(x.status_verifikasi)), h('td', { class: 'act' }, aksiPembayaran(x, muatUlang))))
          : h('tr', {}, h('td', { colspan: 8, class: 'muted' }, 'Belum ada pembayaran.'))))),
    h('div', { class: 'actions' }, h('button', { class: 'btn ghost', onclick: () => { tutupModal(); formTabel('pesanan', ps, {}, muatLuar); } }, 'Ubah data pesanan'), h('button', { class: 'btn', onclick: tutupModal }, 'Tutup'))),
  { wide: true });
}

// Ubah status semua kartu satu pesanan (menu "Ubah status semua kartu di pesanan terpilih" di Google Sheets).
// Satu UPDATE: kalau satu baris ditolak trigger (BR-xx), tidak ada yang berubah.
function ubahStatusSemua(idPesanan, kode, sesudah) {
  const sel = h('select', { class: 'small' }, h('option', { value: '' }, 'Ubah status semua kartu…'),
    ENUM.stBaris.filter(s => s !== 'DIREFUND').map(s => h('option', { value: s }, label(s))));
  return h('div', { class: 'row' }, sel, h('button', { class: 'btn soft small', onclick: async () => {
    const st = sel.value;
    if (!st) return toast('Pilih status dulu', true);
    if (!await konfirmasi(`Ubah semua kartu ${kode} (kecuali yang sudah selesai/batal/refund) menjadi ${label(st)}?`)) return sesudah();
    const { data, error } = await sb.from('baris_pesanan').update({ status: st }).eq('id_pesanan', idPesanan)
      .not('status', 'in', '(SELESAI,DIBATALKAN,DIREFUND)').neq('status', st).select('no_baris');
    if (error) { gagal(error); return sesudah(); }
    toast(`${kode}: ${data.length} baris kartu menjadi ${label(st)}`); sesudah();
  } }, 'Terapkan'));
}

// Tambah pesanan manual (pesanan dari DM TikTok / WhatsApp) memakai fn_buat_pesanan yang sama dengan form publik
function formPesananManual(sesudah) {
  const f = {};
  const inp = (k, attrs = {}) => (f[k] = h('input', attrs));
  const fld = (l, el, req) => h('div', {}, h('label', {}, l, req ? h('span', { class: 'req' }, ' *') : ''), el);
  const daftarItem = h('div', {}), daftarCustom = h('div', {});
  const barisItem = () => {
    const kode = h('input', { placeholder: 'MC-0001', style: { width: '9rem' } }), qty = h('input', { type: 'number', min: 1, value: 1, style: { width: '4.5rem' } });
    const info = h('span', { class: 'small muted' });
    kode.addEventListener('change', async () => {
      const k = kode.value.trim().toUpperCase(); kode.value = k; info.textContent = '';
      if (!k) return;
      const { data } = await sb.from('penawaran').select('harga_final, status, produk(nama_produk)').eq('kode_produk', k).maybeSingle();
      info.textContent = data ? `${data.produk?.nama_produk || ''} · ${rp(data.harga_final)}${data.status !== 'TERSEDIA' ? ' · ' + label(data.status) : ''}` : 'Kode tidak ada di katalog';
    });
    const el = h('div', { class: 'row', style: { marginBottom: '.35rem' } }, kode, qty, info, h('button', { type: 'button', class: 'btn danger small', onclick: () => el.remove() }, '×'));
    el.ambil = () => kode.value.trim() ? { kode: kode.value.trim().toUpperCase(), qty: Math.max(1, +qty.value || 1) } : null;
    daftarItem.append(el);
  };
  const barisCustom = () => {
    const link = h('input', { type: 'url', placeholder: 'https://… (link toko China)', style: { width: '22rem' } }), rmb = h('input', { type: 'number', min: 0.01, step: 0.01, placeholder: 'Harga ¥', style: { width: '7rem' } }),
      qty = h('input', { type: 'number', min: 1, value: 1, style: { width: '4.5rem' } });
    const el = h('div', { class: 'row', style: { marginBottom: '.35rem' } }, link, rmb, qty, h('button', { type: 'button', class: 'btn danger small', onclick: () => el.remove() }, '×'));
    el.ambil = () => link.value.trim() ? { link: link.value.trim(), rmb: +rmb.value, qty: Math.max(1, +qty.value || 1) } : null;
    daftarCustom.append(el);
  };
  barisItem();
  f.sumber = h('select', {}, [['DM_TIKTOK', 'DM TikTok'], ['WHATSAPP', 'WhatsApp'], ['MANUAL', 'Manual']].map(([v, l]) => h('option', { value: v }, l)));
  f.voucher = h('input', { type: 'checkbox' });
  f.catatan = h('textarea', {});
  const form = h('form', {},
    h('h2', { style: { marginTop: 0 } }, 'Tambah pesanan manual'),
    h('p', { class: 'small muted' }, 'Untuk pesanan dari DM TikTok atau WhatsApp. Aturan harga, promo, dan referral sama dengan form publik. Client baru dibuat otomatis, client lama diperbarui menurut username.'),
    h('div', { class: 'grid2' },
      fld('Username TikTok', inp('user', { required: true, placeholder: 'tanpa @' }), true), fld('Nama penerima', inp('nama', { required: true }), true),
      fld('No. WhatsApp', inp('wa', { required: true, placeholder: '08…' }), true), fld('Sumber', f.sumber),
      fld('Email', inp('email', { type: 'email' })), fld('Username Shopee', inp('shopee')),
      fld('Kode referral teman', inp('ref', { placeholder: 'opsional' })), h('div', {}, h('label', {}, f.voucher, ' Pakai voucher referral milik client'))),
    h('h3', {}, 'Kartu dari katalog'), daftarItem, h('button', { type: 'button', class: 'btn ghost small', onclick: barisItem }, '+ Kartu'),
    h('h3', {}, 'Custom CO'), daftarCustom, h('button', { type: 'button', class: 'btn ghost small', onclick: barisCustom }, '+ Link custom'),
    fld('Catatan', f.catatan),
    h('div', { class: 'actions' }, h('button', { class: 'btn ghost', type: 'button', onclick: tutupModal }, 'Batal'), h('button', { class: 'btn', type: 'submit' }, 'Buat pesanan')));
  form.addEventListener('submit', async e => {
    e.preventDefault();
    const items = [...daftarItem.children].map(x => x.ambil()).filter(Boolean);
    const custom = [...daftarCustom.children].map(x => x.ambil()).filter(Boolean);
    if (!items.length && !custom.length) return toast('Isi minimal satu kartu atau link custom', true);
    if (custom.some(c => !(c.rmb > 0))) return toast('Isi harga ¥ untuk setiap link custom', true);
    const wa = f.wa.value.replace(/\D/g, '').replace(/^62/, '0');
    if (!/^08\d{7,13}$/.test(wa)) return toast('Nomor WhatsApp harus diawali 08 dan 9-15 digit', true);
    const btn = form.querySelector('button[type=submit]'); btn.disabled = true;
    const { data: kode, error } = await sb.rpc('fn_buat_pesanan', {
      p_username: f.user.value, p_nama: f.nama.value, p_wa: wa, p_email: f.email.value || null, p_shopee: f.shopee.value || null,
      p_items: items, p_custom: custom, p_kode_ref: f.ref.value || null, p_pakai_voucher: f.voucher.checked, p_catatan: f.catatan.value || null, p_sumber: f.sumber.value
    });
    btn.disabled = false;
    if (error) return gagal(error);
    toast(`Pesanan ${kode} dibuat`); sesudah?.();
    const { data: baru } = await sb.from('pesanan').select('id_pesanan').eq('kode_pesanan', kode).single();
    if (baru) detailPesanan(baru.id_pesanan, sesudah); else tutupModal();
  });
  modal(form, { wide: true });
}

// ======================= LAPORAN =======================
async function layarLaporan(isi, kunci) {
  const spec = LAPORAN[kunci];
  const st = { hal: 0, q: '', f: {} };
  const tbody = h('tbody'), info = h('span', { class: 'muted small' }), pager = h('div', { class: 'row' });
  const cari = h('input', { type: 'search', placeholder: 'Cari…', title: 'Cari di: ' + (spec.cari || []).join(', ') });
  let tm; cari.addEventListener('input', () => { clearTimeout(tm); tm = setTimeout(() => { st.q = cari.value; st.hal = 0; muat(); }, 300); });
  const filterEl = (spec.filter || []).map(f => h('select', { onchange: e => { st.f[f] = e.target.value; st.hal = 0; muat(); } },
    h('option', { value: '' }, 'Semua ' + label(f).toLowerCase()), spec.filterOpsi[f].map(o => h('option', { value: o }, label(o)))));
  async function muat() {
    let q = sb.from(spec.view).select('*', { count: 'exact' });
    if (st.q && spec.cari) { const t = st.q.replace(/[,()*%]/g, ' ').trim(); if (t) q = q.or(spec.cari.map(c => `${c}.ilike.*${t}*`).join(',')); }
    for (const [k, v] of Object.entries(st.f)) if (v) q = q.eq(k, v);
    const { data, error, count } = await q.order(spec.urut, { ascending: !spec.desc, nullsFirst: false }).range(st.hal * PER, st.hal * PER + PER - 1);
    if (error) return tbody.replaceChildren(h('tr', {}, h('td', { colspan: spec.kolom.length }, h('div', { class: 'notice bad' }, pesanError(error)))));
    tbody.replaceChildren(...data.map(r => h('tr', {}, spec.kolom.map(([k, , t]) => h('td', { class: kelasNum(t) }, tampil(t, r[k]))))));
    if (!data.length) tbody.append(h('tr', {}, h('td', { colspan: spec.kolom.length, class: 'muted' }, 'Belum ada data.')));
    const n = Math.max(1, Math.ceil((count || 0) / PER));
    info.textContent = `${(count || 0).toLocaleString('id-ID')} baris`;
    pager.replaceChildren(h('button', { class: 'btn ghost small', disabled: st.hal <= 0, onclick: () => { st.hal--; muat(); } }, '‹'),
      h('span', { class: 'small muted' }, `${st.hal + 1} / ${n}`),
      h('button', { class: 'btn ghost small', disabled: st.hal >= n - 1, onclick: () => { st.hal++; muat(); } }, '›'));
  }
  ganti(isi, h('div', { class: 'mo' }, spec.mo), h('h1', {}, spec.judul), h('p', { class: 'sub' }, `Sumber: view ${spec.view} (hanya baca).`),
    h('div', { class: 'toolbar' }, spec.cari ? cari : null, filterEl, h('span', { class: 'spacer' }), info, pager),
    h('div', { class: 'tbl-wrap' }, h('table', {}, h('thead', {}, h('tr', {}, spec.kolom.map(([, l, t]) => h('th', { class: kelasNum(t) }, l)))), tbody)));
  muat();
}

// ======================= DASHBOARD & ANTRIAN =======================
async function layarDashboard(isi) {
  ganti(isi, h('div', { class: 'mo' }, 'MO-35'), h('h1', {}, 'Dashboard'), h('div', { class: 'loading' }, 'Memuat…'));
  const [d, progres, dist, kurs, ref, bayar, bulan, siap] = await Promise.all([
    sb.from('v_dashboard').select('*').single(),
    sb.from('v_progres_kartu').select('*').order('urutan'),
    sb.from('v_ringkas_distributor').select('*').order('distributor', { ascending: false }),
    sb.from('v_kurs_tarif_aktif').select('*').order('urutan'),
    sb.from('v_referral_terpakai').select('*'),
    sb.from('pembayaran').select('*, pesanan(kode_pesanan, client(username_tiktok))').eq('status_verifikasi', 'MENUNGGU').order('waktu_kirim'),
    sb.from('v_ringkas_6_bulan').select('*').order('bulan'),
    sb.from('v_batch_progres').select('*').eq('status', 'MENGUMPULKAN')
  ]);
  if (d.error) return ganti(isi, h('h1', {}, 'Dashboard'), h('div', { class: 'notice bad' }, pesanError(d.error)));
  const x = d.data;
  const stat = (k, v, href) => h(href ? 'a' : 'div', { class: 'stat', href, style: { textDecoration: 'none', color: 'inherit' } }, h('div', { class: 'k' }, k), h('div', { class: 'v' }, v));
  const blok = (judul, ...isiBlok) => h('div', { class: 'card' }, h('h2', { style: { marginTop: 0 } }, judul), ...isiBlok);
  const data = res => res.error ? [] : (res.data || []);
  const maks = Math.max(1, ...data(progres).map(r => Number(r.kartu)));
  const ds = data(dist), tot = ds.reduce((a, r) => ({ kartu: a.kartu + +r.kartu, omzet: a.omzet + +r.omzet, modal: a.modal + +r.modal, profit: a.profit + +r.profit }), { kartu: 0, omzet: 0, modal: 0, profit: 0 });
  tot.distributor = 'Total'; tot.margin_persen = tot.omzet ? Math.round(1000 * tot.profit / tot.omzet) / 10 : 0;
  const nf = new Intl.NumberFormat('id-ID', { maximumFractionDigits: 2 });
  const namaBulan = b => new Date(b + 'T00:00:00').toLocaleDateString('id-ID', { month: 'short', year: 'numeric' });
  const muatUlang = () => layarDashboard(isi);

  ganti(isi, h('div', { class: 'mo' }, 'MO-35'), h('h1', {}, 'Dashboard'),
    h('p', { class: 'sub' }, `Halo ${sesi.nama}. Sama seperti tab Beranda di Google Sheets, semua angka dihitung otomatis dari database.`),
    h('h2', {}, 'Ringkasan'),
    h('div', { class: 'stats' },
      stat('Total pesanan', x.total_pesanan, '#/staf/t/pesanan'), stat('Pesanan berjalan', x.pesanan_berjalan, '#/staf/t/pesanan'),
      stat('Omzet', rp(x.omzet)), stat('Dana masuk', rp(x.dana_masuk)), stat('Sisa tagihan', rp(x.sisa_tagihan), '#/staf/l/tagihan'),
      stat('Profit estimasi', rp(x.profit_estimasi)),
      stat('Pembayaran belum dicek', x.pembayaran_belum_dicek, '#/staf/t/pembayaran'), stat('Belum bayar / DP kurang', x.belum_bayar_dp_kurang ?? '-', '#/staf/t/pesanan'),
      stat('Kartu siap checkout', x.kartu_siap_checkout, '#/staf/antrian'), stat('Pesanan siap kirim', x.pesanan_siap_kirim ?? '-', '#/staf/antrian'),
      stat('Produk di katalog', x.produk_di_katalog ?? '-', '#/staf/t/penawaran'), stat('Kode referral aktif', x.kode_referral_aktif ?? '-', '#/staf/t/kode_referral')),
    h('div', { class: 'grid2' },
      blok('Progres kartu',
        h('div', { class: 'tbl-wrap' }, h('table', {}, h('thead', {}, h('tr', {}, h('th', {}, 'Status'), h('th', { class: 'num' }, 'Kartu'), h('th', { style: { width: '45%' } }, 'Grafik'))),
          h('tbody', {}, data(progres).map(r => h('tr', {}, h('td', {}, label(r.status)), h('td', { class: 'num' }, r.kartu),
            h('td', {}, h('div', { class: 'bar' }, h('span', { style: { width: `${100 * r.kartu / maks}%` } }))))))))),
      h('div', {},
        blok('Per distributor', tabelSederhana(ds.length ? [...ds, tot] : [], [['distributor', 'Distributor'], ['kartu', 'Kartu', 'int'], ['omzet', 'Omzet', 'uang'], ['modal', 'Modal', 'uang'], ['profit', 'Profit', 'uang'], ['margin_persen', 'Margin %', 'angka']])),
        blok('Kurs & tarif aktif',
          tabelSederhana(data(kurs).map(r => ({ ...r, tampil: r.nilai == null ? '-' : r.rupiah ? rp(r.nilai) : nf.format(r.nilai) })), [['nama', 'Komponen'], ['tampil', 'Nilai']]),
          h('div', { class: 'row' },
            h('button', { class: 'btn soft small', onclick: async e => {
              e.target.disabled = true;
              const { data: v, error } = await sb.rpc('fn_perbarui_kurs_live');
              e.target.disabled = false;
              if (error) return gagal(error);
              toast(`Kurs CNY live: ${nf.format(v)}`); muatUlang();
            } }, 'Perbarui kurs live sekarang'),
            h('span', { class: 'small muted' }, 'Kurs live diperbarui otomatis tiap hari pukul 08.00 WIB. Ubah lainnya di ', h('a', { href: '#/staf/t/parameter' }, 'Parameter'), ' atau ', h('a', { href: '#/staf/t/tarif_shipper' }, 'Tarif shipper'), '.'))))),
    blok('Pembayaran belum diverifikasi', data(bayar).length
      ? tabelAksi(data(bayar).map(r => ({ ...r, kode: r.pesanan?.kode_pesanan, username: r.pesanan?.client?.username_tiktok })),
        [['kode', 'Order ID'], ['username', 'Username'], ['jenis', 'Jenis'], ['nominal', 'Nominal', 'uang'], ['waktu_kirim', 'Waktu', 'waktu'], ['kode_pembayaran', 'ID Bayar']],
        r => aksiPembayaran(r, muatUlang))
      : h('div', { class: 'notice ok' }, 'Semua pembayaran sudah dicek.')),
    blok('Kode referral terpakai', data(ref).length
      ? tabelSederhana(data(ref), [['kode', 'Kode'], ['pemilik', 'Pemilik'], ['dipakai_oleh', 'Dipakai oleh'], ['dipakai_di', 'Order ID'], ['status_kode', 'Status kode', 'enum'], ['status_voucher', 'Status voucher', 'enum'], ['berlaku_sampai', 'Berlaku s.d.', 'tgl']])
      : h('div', { class: 'notice' }, 'Belum ada kode yang dipakai.')),
    blok('6 bulan terakhir', tabelSederhana(data(bulan).map(r => ({ ...r, nama: namaBulan(r.bulan) })),
      [['nama', 'Bulan'], ['pesanan', 'Pesanan', 'int'], ['omzet', 'Omzet', 'uang'], ['profit_estimasi', 'Profit estimasi', 'uang'], ['dana_masuk', 'Dana masuk', 'uang']])),
    blok('Batch sedang mengumpulkan (minimal 1 kg)',
      tabelSederhana(data(siap), [['kode_batch', 'Batch'], ['nama_shipper', 'Shipper'], ['jumlah_kartu', 'Kartu', 'int'], ['berat_estimasi_kg', 'Berat est. (kg)', 'angka'], ['min_berat_kg', 'Min (kg)', 'angka']])),
    h('p', { class: 'small muted' }, 'Laba bersih setelah biaya kemasan dan operasional ada di ', h('a', { href: '#/staf/l/laba_bulanan' }, 'Laporan laba bulanan'), '.'));
}
function tabelSederhana(rows, kolom) {
  if (!rows.length) return h('div', { class: 'notice' }, 'Belum ada data.');
  return h('div', { class: 'tbl-wrap' }, h('table', {}, h('thead', {}, h('tr', {}, kolom.map(([, l, t]) => h('th', { class: kelasNum(t) }, l)))),
    h('tbody', {}, rows.map(r => h('tr', {}, kolom.map(([k, , t]) => h('td', { class: kelasNum(t) }, tampil(t, r[k]))))))));
}

async function layarAntrian(isi) {
  ganti(isi, h('h1', {}, 'Antrian kerja'), h('div', { class: 'loading' }, 'Memuat…'));
  const now = new Date().toISOString();
  const [konf, bayar, lewat, siap, cek, kirim] = await Promise.all([
    sb.from('v_pesanan_tagihan').select('id_pesanan,kode_pesanan,waktu_pesan,jumlah_kartu,subtotal').eq('progres_pesanan', 'MENUNGGU_KONFIRMASI').order('waktu_pesan'),
    sb.from('pembayaran').select('*, pesanan(kode_pesanan)').eq('status_verifikasi', 'MENUNGGU').order('waktu_kirim'),
    sb.from('v_pesanan_tagihan').select('id_pesanan,kode_pesanan,batas_bayar_dp,total_tagihan').eq('progres_pesanan', 'MENUNGGU_PEMBAYARAN').lt('batas_bayar_dp', now).lte('dibayar', 0),
    sb.from('baris_pesanan').select('qty, modal_satuan, penawaran(kode_produk, shipper(nama_shipper), toko(nama_toko))').eq('status', 'SIAP_CHECKOUT'),
    sb.from('baris_pesanan').select('id_pesanan,no_baris,qty,pesanan(kode_pesanan),penawaran(kode_produk)').eq('status', 'TIBA_DI_GUDANG_ID').eq('kondisi', 'BELUM_DICEK'),
    sb.from('v_pesanan_tagihan').select('id_pesanan,kode_pesanan,id_client,total_tagihan').eq('status_bayar', 'LUNAS').eq('progres_pesanan', 'TIBA_DI_GUDANG_ID')
  ]);
  const blok = (judul, peran, res, isiFn) => h('div', { class: 'card' },
    h('div', { class: 'row' }, h('h2', { style: { margin: 0 } }, judul), h('span', { class: 'pill gray' }, peran), res.error ? null : h('span', { class: 'badge' }, (res.data || []).length)),
    res.error ? h('p', { class: 'small muted' }, 'Tidak dapat dibaca dengan peran Anda.') : (res.data.length ? isiFn(res.data) : h('p', { class: 'small muted' }, 'Kosong.')));
  // MO-28: siap checkout per shipper & toko
  const grup = {};
  (siap.data || []).forEach(b => {
    const k = `${b.penawaran?.shipper?.nama_shipper || 'CiG Logistics'} · ${b.penawaran?.toko?.nama_toko || 'Custom CO'}`;
    grup[k] = grup[k] || { kartu: 0, modal: 0, baris: 0 };
    grup[k].kartu += b.qty; grup[k].modal += b.qty * (b.modal_satuan || 0); grup[k].baris++;
  });
  ganti(isi, h('h1', {}, 'Antrian kerja per peran'), h('p', { class: 'sub' }, 'Pekerjaan yang menunggu tindakan, dikelompokkan menurut peran (BR-54..58).'),
    blok('Pesanan menunggu konfirmasi stok', 'CS', konf, rows => tabelAksi(rows, [['kode_pesanan', 'Kode'], ['waktu_pesan', 'Waktu', 'waktu'], ['jumlah_kartu', 'Kartu', 'int'], ['subtotal', 'Subtotal', 'uang']],
      r => h('button', { class: 'btn soft small', onclick: () => detailPesanan(r.id_pesanan, () => layarAntrian(isi)) }, 'Buka'))),
    blok('Pembayaran menunggu verifikasi', 'CS', bayar, rows => tabelAksi(rows.map(r => ({ ...r, kode: r.pesanan?.kode_pesanan })),
      [['kode_pembayaran', 'Kode'], ['kode', 'Pesanan'], ['jenis', 'Jenis'], ['nominal', 'Nominal', 'uang'], ['metode', 'Metode'], ['waktu_kirim', 'Dikirim', 'waktu']],
      r => aksiPembayaran(r, () => layarAntrian(isi)))),
    blok('Lewat batas bayar DP (BR-28)', 'CS', lewat, rows => tabelAksi(rows, [['kode_pesanan', 'Kode'], ['batas_bayar_dp', 'Batas DP', 'waktu'], ['total_tagihan', 'Total', 'uang']],
      r => h('button', { class: 'btn soft small', onclick: () => detailPesanan(r.id_pesanan, () => layarAntrian(isi)) }, 'Buka'))),
    blok('Siap checkout per toko (MO-28)', 'Procurement', { data: Object.entries(grup).map(([k, v]) => ({ k, ...v })) },
      rows => h('div', {}, tabelSederhana(rows, [['k', 'Shipper · toko'], ['baris', 'Baris', 'int'], ['kartu', 'Kartu', 'int'], ['modal', 'Modal', 'uang']]),
        h('p', {}, h('a', { href: '#/staf/t/checkout_toko' }, 'Buat checkout dan isi baris →')))),
    blok('Tiba di gudang, kondisi belum dicek (BR-41)', 'Procurement', cek, rows => tabelAksi(rows.map(r => ({ ...r, kode: r.pesanan?.kode_pesanan, item: r.penawaran?.kode_produk || 'Custom' })),
      [['kode', 'Pesanan'], ['no_baris', 'No', 'int'], ['item', 'Item'], ['qty', 'Qty', 'int']],
      r => h('button', { class: 'btn soft small', onclick: () => detailPesanan(r.id_pesanan, () => layarAntrian(isi)) }, 'Cek'))),
    blok('Pesanan lunas & tiba, siap dikirim', 'PD', kirim, rows => h('div', {}, tabelSederhana(rows, [['kode_pesanan', 'Kode'], ['total_tagihan', 'Total', 'uang']]),
      h('p', {}, h('a', { href: '#/staf/t/pengiriman' }, 'Buat pengiriman →')))));
}
function tabelAksi(rows, kolom, aksi) {
  return h('div', { class: 'tbl-wrap' }, h('table', {}, h('thead', {}, h('tr', {}, kolom.map(([, l, t]) => h('th', { class: kelasNum(t) }, l)), h('th', {}))),
    h('tbody', {}, rows.map(r => h('tr', {}, kolom.map(([k, , t]) => h('td', { class: kelasNum(t) }, tampil(t, r[k]))), h('td', { class: 'act' }, aksi(r)))))));
}

// ======================= EMAIL OTOMATIS =======================
// Pengganti MailApp di Apps Script: antrian_email diisi trigger database, dikirim pg_cron tiap menit lewat API Brevo.
async function layarEmail(isi) {
  ganti(isi, h('h1', {}, 'Email otomatis'), h('div', { class: 'loading' }, 'Memuat…'));
  const [cfg, st, log] = await Promise.all([
    sb.from('pengaturan_email').select('*'),
    sb.rpc('fn_status_email'),
    sb.from('antrian_email').select('*, pesanan(kode_pesanan)').order('id_email', { ascending: false }).limit(50)
  ]);
  if (cfg.error) return ganti(isi, h('h1', {}, 'Email otomatis'), h('div', { class: 'notice warn' }, 'Hanya Owner yang dapat mengatur email. ', pesanError(cfg.error)));
  const v = Object.fromEntries(cfg.data.map(r => [r.kunci, r.nilai]));
  const f = {
    AKTIF: h('input', { type: 'checkbox', checked: v.AKTIF === 'true' }),
    NOTIF_ADMIN: h('input', { type: 'checkbox', checked: v.NOTIF_ADMIN === 'true' }),
    EMAIL_PENGIRIM: h('input', { type: 'email', value: v.EMAIL_PENGIRIM || '', placeholder: 'email pengirim yang sudah diverifikasi di Brevo' }),
    NAMA_PENGIRIM: h('input', { value: v.NAMA_PENGIRIM || '' }),
    EMAIL_ADMIN: h('input', { type: 'email', value: v.EMAIL_ADMIN || '', placeholder: 'email kamu untuk notifikasi order & pembayaran' }),
    URL_SITUS: h('input', { type: 'url', value: v.URL_SITUS || '' })
  };
  const fld = (l, el, hint) => h('div', {}, h('label', {}, l, hint ? h('span', { class: 'hint' }, ' ' + hint) : ''), el);
  const simpan = async () => {
    for (const [k, el] of Object.entries(f)) {
      const nilai = el.type === 'checkbox' ? String(el.checked) : (el.value.trim() || null);
      const { error } = await sb.from('pengaturan_email').update({ nilai }).eq('kunci', k);
      if (error) return gagal(error);
    }
    toast('Pengaturan email tersimpan'); layarEmail(isi);
  };
  const uji = async e => {
    e.target.disabled = true;
    const { data, error } = await sb.rpc('fn_email_uji');
    e.target.disabled = false;
    if (error) return gagal(error);
    toast(data ? 'Email uji terkirim ke email admin' : 'Email uji belum terkirim, lihat log di bawah', !data); layarEmail(isi);
  };
  ganti(isi, h('h1', {}, 'Email otomatis'),
    h('p', { class: 'sub' }, 'Pengganti email dari Apps Script. Pelanggan yang mengisi email dapat: pesanan diterima, konfirmasi + link bayar, pembayaran diterima, dan tagihan pelunasan. Kamu dapat: order baru, pembayaran masuk, dan ringkasan harian 08.00 WIB.'),
    st.data?.ada_kunci ? h('div', { class: 'notice ok' }, 'API key Brevo sudah tersimpan di Supabase Vault.')
      : h('div', { class: 'notice warn' }, 'Belum ada API key. Demi keamanan, API key tidak diisi lewat situs: buka Supabase Dashboard > Project Settings > Vault > Add new secret, nama ', h('code', {}, 'brevo_api_key'), ', isi dengan API key Brevo (izin Transactional email: All).'),
    h('div', { class: 'card' },
      h('div', { class: 'grid2' },
        fld('URL situs', f.URL_SITUS, '(untuk link di email)'),
        fld('Email pengirim', f.EMAIL_PENGIRIM), fld('Nama pengirim', f.NAMA_PENGIRIM),
        fld('Email admin', f.EMAIL_ADMIN),
        h('div', {}, h('label', {}, f.AKTIF, ' Kirim email otomatis'), h('label', {}, f.NOTIF_ADMIN, ' Kirim notifikasi ke email admin'))),
      h('div', { class: 'actions' }, h('button', { class: 'btn soft', onclick: uji }, 'Kirim email uji'), h('button', { class: 'btn', onclick: simpan }, 'Simpan'))),
    h('h2', {}, 'Log 50 email terakhir'),
    log.error ? h('div', { class: 'notice bad' }, pesanError(log.error)) :
      tabelSederhana(log.data.map(r => ({ ...r, kode: r.pesanan?.kode_pesanan })),
        [['dibuat_pada', 'Waktu', 'waktu'], ['jenis', 'Jenis', 'enum'], ['kode', 'Pesanan'], ['penerima', 'Penerima'], ['subjek', 'Subjek'], ['status', 'Status', 'enum'], ['keterangan', 'Keterangan']]));
}

function layarMO(isi) {
  ganti(isi, h('h1', {}, 'Peta Management Objective'),
    h('p', { class: 'sub' }, 'Setiap MO pada laporan (11_MO_queries.sql) dan layar situs yang memenuhinya.'),
    h('div', { class: 'tbl-wrap' }, h('table', {}, h('thead', {}, h('tr', {}, h('th', {}, 'MO'), h('th', {}, 'Kebutuhan'), h('th', {}, 'Layar'))),
      h('tbody', {}, PETA_MO.map(([mo, ket, r]) => {
        const href = r.startsWith('#') ? r : '#/staf/' + r;
        const nama = r.startsWith('t/') ? TABEL[r.slice(2)]?.judul : r.startsWith('l/') ? LAPORAN[r.slice(2)]?.judul : r === '#/katalog' ? 'Katalog publik' : label(r);
        return h('tr', {}, h('td', {}, h('b', {}, mo)), h('td', {}, ket), h('td', {}, h('a', { href }, nama)));
      })))));
}
