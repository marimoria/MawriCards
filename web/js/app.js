// app.js — router hash situs MawriCards.
import { $, h, mount, gagal, pesanError, hitungKeranjang, params } from './core.js';
import { halamanKatalog, halamanPesan, halamanCek, halamanBayar } from './publik.js';
import { halamanStaf } from './admin.js';

// ---------- router ----------
const RUTE = { katalog: halamanKatalog, pesan: halamanPesan, cek: halamanCek, bayar: halamanBayar, staf: halamanStaf };
async function jalan() {
  const [path] = location.hash.replace(/^#\/?/, '').split('?');
  const [utama, ...sisa] = path.split('/');
  const fn = RUTE[utama] || halamanKatalog;
  document.querySelector('main').classList.toggle('lebar', utama === 'staf');
  document.querySelectorAll('#nav a').forEach(a => a.classList.toggle('active', a.dataset.r === (RUTE[utama] ? utama : 'katalog')));
  $('#nav').classList.remove('open');
  try { await fn(sisa, params()); } catch (e) { gagal(e); mount(h('div', { class: 'notice bad' }, pesanError(e))); }
}
window.addEventListener('hashchange', jalan);
$('#menuBtn').addEventListener('click', () => $('#nav').classList.toggle('open'));
hitungKeranjang();
jalan();
