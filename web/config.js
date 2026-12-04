// Konfigurasi situs. Kunci publishable aman dipakai di browser: semua akses tetap dibatasi RLS di Supabase.
window.MAWRI_CONFIG = {
  supabaseUrl: 'https://axjghwxqodzrpjxapjfo.supabase.co',
  supabaseKey: 'sb_publishable_Ad_bib3IrVNA8v61H5y8Cg_AFZ-WNqY',
  bucketBukti: 'bukti-bayar',
  // Isi data pembayaran di bawah ini (ditampilkan di halaman Bayar).
  pembayaran: {
    bca: { nomor: 'ISI_NOMOR_REKENING', atasNama: 'ISI_NAMA_PEMILIK' },
    qrisGambar: 'img/qris.png'   // taruh gambar QRIS di web/img/qris.png
  },
  kontak: { tiktok: 'mawricards', whatsapp: '' }
};
