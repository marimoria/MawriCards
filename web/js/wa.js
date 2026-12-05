// wa.js — pesan WhatsApp siap kirim (pengganti kolom "Kirim WA" / "Pesan Konfirmasi" / "Kirim Tagihan Pelunasan" di Google Sheets)
import { sb, h, rp, modal, tutupModal, toast, gagal } from './core.js';

const C = window.MAWRI_CONFIG;
const situs = () => location.href.split('#')[0];
const jam = d => new Date(d).toLocaleString('id-ID', { day: '2-digit', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit', timeZone: 'Asia/Jakarta' });
const hari = d => new Date(d).toLocaleDateString('id-ID', { day: '2-digit', month: 'short', year: 'numeric', timeZone: 'Asia/Jakarta' });

// 08xx -> 628xx untuk tautan wa.me
export function nomorWa(no) { return String(no || '').replace(/\D/g, '').replace(/^0/, '62'); }

function infoBayar() {
  const b = C.pembayaran?.bca || {};
  const baris = [];
  if (b.nomor && !/^ISI/.test(b.nomor)) baris.push(`BCA ${b.nomor} a.n. ${b.atasNama || ''}`.trim());
  baris.push('QRIS MawriCards (gambar ada di halaman pembayaran)');
  return baris.join('\n');
}
export function linkBayar(p, jenis, nominal) {
  return `${situs()}#/bayar?kode=${p.kode_pesanan}&wa=${String(p.no_whatsapp).slice(-4)}&jenis=${jenis}&nominal=${Math.round(nominal)}`;
}
const linkCek = p => `${situs()}#/cek?kode=${p.kode_pesanan}&wa=${String(p.no_whatsapp).slice(-4)}`;
const barisItem = x => `• ${x.kode_produk === 'CUSTOM' ? 'Custom CO' : x.kode_produk + ' ' + x.nama_produk} x${x.qty} = ${rp(x.subtotal)}`
  + (x.nama_promo ? ' (harga promo)' : '') + (x.wajib_lunas ? ' (bayar lunas)' : '');

// p = baris v_pesanan_lengkap, items = baris v_item_pesanan
export function pesanKonfirmasi(p, items) {
  const ada = items.filter(x => !['DIBATALKAN', 'DIREFUND'].includes(x.status));
  const habis = items.filter(x => x.status === 'DIBATALKAN');
  if (!ada.length) {
    return `Halo ${p.username_tiktok}! Maaf banget, semua kartu di pesanan MawriCards *${p.kode_pesanan}* ternyata sudah habis 🙏\n\n`
      + habis.map(x => `• ${x.kode_produk} ${x.nama_produk}`).join('\n')
      + '\n\nKamu belum perlu bayar apa-apa. Kalau mau, aku bisa bantu carikan kartu lain ya.';
  }
  const total = Number(p.total_tagihan), dp = Number(p.dp_minimum), lunas = dp >= total;
  return `Halo ${p.username_tiktok}! Pesanan MawriCards kamu sudah dicek 💜\nOrder ID: *${p.kode_pesanan}*\n\n`
    + '*Tersedia:*\n' + ada.map(barisItem).join('\n')
    + (habis.length ? '\n\n*Sudah habis (tidak ditagih):*\n' + habis.map(x => `• ${x.kode_produk} ${x.nama_produk}`).join('\n') : '')
    + `\n\nSubtotal: ${rp(p.subtotal)}` + (Number(p.diskon_referral) > 0 ? `\nDiskon referral: -${rp(p.diskon_referral)}` : '')
    + `\n*Total: ${rp(total)}*\n*Bayar sekarang ${lunas ? '(lunas)' : '(DP minimum)'}: ${rp(dp)}*`
    + (lunas ? '' : `\nSisanya ${rp(total - dp)} dilunasi setelah kartu tiba di gudang Indonesia.`)
    + `\n\nBayar ke:\n${infoBayar()}\n\nLalu kirim bukti transfer di sini (Order ID sudah terisi):\n${linkBayar(p, lunas ? 'PELUNASAN' : 'DP', dp)}`
    + (p.batas_bayar_dp ? `\n\nBatas bayar: *${jam(p.batas_bayar_dp)} WIB*. Lewat dari itu pesanan bisa dibatalkan ya.` : '');
}

export function pesanPelunasan(p) {
  return `Halo ${p.username_tiktok}! Kartu pesanan MawriCards *${p.kode_pesanan}* sudah tiba di gudang Indonesia 🎉\n\n`
    + `Total: ${rp(p.total_tagihan)}\nSudah dibayar: ${rp(p.dibayar)}` + (Number(p.denda) > 0 ? `\nDenda telat: ${rp(p.denda)}` : '')
    + `\n*Sisa pelunasan: ${rp(p.sisa_tagihan)}*`
    + (p.batas_pelunasan ? `\nBatas pelunasan: *${hari(p.batas_pelunasan)}* (lewat dari itu ada denda per hari).` : '')
    + `\n\nBayar ke:\n${infoBayar()}\n\nLalu kirim bukti transfer di sini:\n${linkBayar(p, 'PELUNASAN', p.sisa_tagihan)}`
    + '\n\nSetelah lunas, kami kirim link Shopee untuk ongkir ke rumahmu ya.';
}

export function pesanTerimaBayar(p, bayar) {
  const sisa = Number(p.sisa_tagihan);
  return `Halo ${p.username_tiktok}! Pembayaran ${bayar.jenis} sebesar ${rp(bayar.nominal)} untuk pesanan *${p.kode_pesanan}* sudah kami terima. Terima kasih 💜\n\n`
    + (sisa > 0 ? `Sisa tagihan: ${rp(sisa)}, dibayar setelah kartu tiba di gudang Indonesia. Kami kabari lagi ya.`
      : 'Pesanan sudah LUNAS. Link Shopee untuk ongkir dikirim setelah kartu siap dikirim.')
    + `\n\nCek status pesanan: ${linkCek(p)}`;
}

export function pesanKirim(p) {
  return `Halo ${p.username_tiktok}! Pesanan *${p.kode_pesanan}* sudah siap dikirim 📦\n\n`
    + (p.link_shopee ? `Silakan checkout ongkir di Shopee lewat link ini:\n${p.link_shopee}\n\n` : 'Link Shopee untuk ongkir menyusul ya.\n\n')
    + (p.resi ? `Resi: ${p.resi}${p.kurir ? ' (' + p.kurir + ')' : ''}\n\n` : '')
    + `Cek status pesanan: ${linkCek(p)}`;
}

// pr = baris promo, items = v_promo_sisa + v_penawaran_harga (nama_produk, harga_jual, status_akhir)
export function pesanPromoGrup(pr, items) {
  const waktu = new Date(pr.selesai).toLocaleString('id-ID', { weekday: 'short', day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit', timeZone: 'Asia/Jakarta' });
  const baris = items.map(x => {
    const habisStok = x.status_akhir && x.status_akhir !== 'TERSEDIA';
    const status = habisStok ? 'SOLD OUT' : Number(x.sisa) > 0
      ? `${rp(x.harga_promo)} (normal ${rp(x.harga_jual)}) · promo ${x.terklaim}/${x.kuota} terklaim`
      : `promo habis, harga normal ${rp(x.harga_jual)}`;
    return `• ${x.kode_produk} ${x.nama_produk || ''}${x.boleh_dp && !habisStok ? ' (boleh DP)' : ''}\n   ${status}`;
  });
  return `*${pr.nama_promo}*\nHarga promo sampai ${waktu} WIB, untuk ${pr.kuota_default} klaim pertama per kartu. Setelah itu harga normal.\n\n`
    + baris.join('\n') + `\n\nKatalog: ${situs()}#/katalog`;
}

// r = baris v_kode_referral_lengkap, ev = event_referral yang sedang berjalan (boleh kosong)
export function pesanReferral(r, ev) {
  const persen = ev ? Number(ev.persen_diskon) : 10, maks = ev ? ev.maks_potongan : 20000, min = ev ? ev.min_belanja : 75000, hariV = ev ? ev.masa_voucher_hari : 30;
  return `Hai ${r.pemilik}! 💜 Makasih udah gabung komunitas MawriCards~\n\nKode referral kamu: *${r.kode}*\n\n`
    + '*⚠️ PENTING, baca dulu ya:*\n'
    + `1. Min. belanja *${rp(min)}* (harga kartu, sebelum ongkir) supaya kode bisa dipakai.\n`
    + `2. Diskon *${persen}%*, maks. potongan *${rp(maks)}* per orang.\n`
    + `3. Kode cuma bisa dipakai *1x* dan *hanya selama event*${ev ? ` (sampai ${hari(ev.selesai)})` : ''}.\n`
    + '4. *Nggak bisa pakai kode sendiri.* Kalau kamu pakai kode teman, kodemu jadi hangus. Kalau kodemu sudah dipakai teman, kamu nggak bisa pakai kode orang lain.\n'
    + '5. Nggak bisa digabung promo lain, dan diskon cuma untuk harga kartu (bukan ongkir).\n\n'
    + '*Cara kerjanya:*\n'
    + `• Kasih kode ini ke 1 teman. Dia tulis *${r.kode}* di form order → langsung dapat diskon ${persen}%.\n`
    + `• Setelah paket temanmu sampai, kamu dapat voucher ${persen}% buat order berikutnya (berlaku ${hariV} hari).\n`
    + '• Kalau pesanan temanmu di-refund penuh, voucher kamu batal.\n\n'
    + 'Jangan post kode ini di publik ya 🤫 Pemakaian yang mencurigakan (akun, rekening, alamat, atau akun Shopee yang sama) = blacklist & diskon batal.\nHappy collecting! 🦄'
    + (ev ? '' : '\n\n(Catatan staf: sedang tidak ada event referral, angka di atas memakai nilai default.)');
}

// Kotak pesan: bisa diedit, disalin, atau dibuka langsung di WhatsApp
export function bukaPesan(judul, teks, noWa, kembali) {
  const area = h('textarea', { style: { minHeight: '320px', fontSize: '.85rem' } }, teks);
  modal(h('div', {}, h('h2', { style: { marginTop: 0 } }, judul),
    h('p', { class: 'small muted' }, noWa ? 'Pesan bisa diedit dulu. "Buka WhatsApp" membuka chat ke nomor client dengan pesan ini.' : 'Pesan bisa diedit dulu. "Buka WhatsApp" membuka WhatsApp, lalu pilih grup atau chat tujuan.'),
    area,
    h('div', { class: 'actions' },
      kembali ? h('button', { class: 'btn ghost', onclick: kembali }, '‹ Kembali') : h('button', { class: 'btn ghost', onclick: tutupModal }, 'Tutup'),
      h('button', { class: 'btn soft', onclick: async () => {
        try { await navigator.clipboard.writeText(area.value); toast('Pesan disalin'); } catch { area.select(); document.execCommand('copy'); toast('Pesan disalin'); }
      } }, 'Salin'),
      h('a', { class: 'btn ok', target: '_blank', rel: 'noopener', onclick: e => { e.currentTarget.href = `https://wa.me/${nomorWa(noWa)}?text=${encodeURIComponent(area.value)}`; } }, 'Buka WhatsApp'))),
  { wide: true });
}

export async function dataPesan(idPesanan) {
  const [p, it] = await Promise.all([
    sb.from('v_pesanan_lengkap').select('*').eq('id_pesanan', idPesanan).single(),
    sb.from('v_item_pesanan').select('*').eq('id_pesanan', idPesanan).order('no_baris')
  ]);
  if (p.error || it.error) { gagal(p.error || it.error); return null; }
  return { p: p.data, items: it.data };
}
