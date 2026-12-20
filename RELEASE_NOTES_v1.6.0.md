# Si-Hemat v1.6.0 — Anti-Double Tagihan Keluarga (Sync Konflik), Deteksi Transfer via Nama Pemilik & Rekonsiliasi Multi-Dompet

Rilis besar untuk memastikan pelunasan tagihan bersama antar HP keluarga dan impor mutasi dari banyak rekening/dompet selalu akurat tanpa transaksi ganda.

## Apa yang Baru di v1.6.0

### 1. Pelunasan Tagihan Keluarga Anti-Double + Dialog Konfirmasi Konflik saat Sync
- **Default Dompet Keluarga:** Saat melunasi tagihan bertipe **Keluarga**, pilihan dompet utama otomatis difilter khusus **Dompet Keluarga** agar tidak salah terpotong dari dompet pribadi.
- **Opsi Talangi 1 Periode Pakai Dompet Pribadi:** Tersedia toggle opsional **`Bayar 1 periode ini pakai Dompet Pribadi`** langsung di layar bayar tagihan bila untuk 1 bulan tertentu perlu ditalangi dari dompet pribadi (status lunas langsung tersinkronisasi ke HP pasangan tanpa membocorkan nama bank maupun saldo dompet pribadi).
- **ID Pelunasan Deterministik:** Jika kedua HP offline melunasi tagihan yang sama di bulan yang sama memakai **Dompet Keluarga yang sama**, saat Wi-Fi Sync otomatis melebur menjadi **1 transaksi saja** (0% dobel, tanpa mengganggu dengan popup).
- **Dialog Konfirmasi Konflik Tagihan saat Sync:** Jika kedua HP offline melunasi tagihan yang sama memakai **dompet berbeda** (*Dompet Keluarga A vs B*, *Dompet Pribadi vs Dompet Keluarga*, atau *Dompet Pribadi A vs B*), layar Sync otomatis menampilkan dialog pilihan dompet mana yang sah — **pilihan yang tidak dipilih langsung dibatalkan & saldonya dikembalikan di KEDUA HP** (tersedia juga opsi *Simpan keduanya* jika memang bayar patungan).

### 2. Pengenalan Transfer ke Dompet Sendiri dari Nama Pemilik Rekening
- **Kolom Nama Pemilik Rekening pada Hint Dompet:** Kini bisa menyimpan nama pemilik rekening sesuai mutasi bank (terenkripsi lokal di HP) di form Tambah/Edit Dompet, serta otomatis dipelajari dari header e-Statement PDF.
- **Deteksi 2 Tingkat (Pasti vs Indikasi):**
  - Jika nama penerima pada mutasi cocok tunggal ke 1 dompet lain (atau dipertegas nama bank), otomatis langsung menjadi **`Transfer`**.
  - Jika e-Statement tidak mencantumkan nomor rekening/bank tujuan dan pemilik memiliki >1 rekening atas nama sama, baris mutasi otomatis diberi badge kuning **`Indikasi Transfer ke Dompet Sendiri`** lengkap dengan tombol **pilih dompet tujuan 1-tap**, tombol **`Bukan Transfer`**, dan chip filter **`Perlu Cek (N)`** di atas daftar review.

### 3. Anti-Double Transfer Lintas 2–3+ Dompet saat Upload Mutasi (2 Arah + Toleransi ±1 Hari)
- **Arah Maju (Dompet Pengirim → Dompet Penerima):** Saat mutasi Dompet 1 sudah mencatat `Transfer (Dompet 1 → Dompet 2)` atau `Transfer (Dompet 1 → Dompet 3)`, lalu mutasi Dompet 2/3 diunggah, transaksi dana masuk (`CR`) dengan nominal sama dalam rentang **±1 hari** otomatis terdeteksi sebagai duplikat lintas dompet (menggunakan *occurrence pool* sehingga jika ada 2 transfer + 1 pemasukan luar bernominal sama, hanya 2 transfer yang dilewati dan pemasukan luar tetap masuk).
- **Arah Terbalik (Dompet Penerima duluan → Dompet Pengirim belakangan):** Jika mutasi Dompet 2 telanjur diunggah lebih dulu sebagai `Pemasukan`, lalu mutasi Dompet 1 diunggah belakangan, sistem otomatis mendeteksi pasangannya dan menandai **`⇄ Gabungkan dengan Pemasukan di <Dompet 2> (anti-dobel)`** — saat disimpan, pemasukan sementara diarsipkan dan diganti dengan 1 baris `Transfer` bersih tanpa saldo dobel.

## Cara Update (Data Aman!)
Install langsung **`Si-Hemat-v1.6.0-arm64-v8a.apk`** di atas versi sebelumnya (`v1.0.x` – `v1.5.1`) pada **kedua HP keluarga**. Ditandatangani dengan *release keystore* resmi yang sama (`CN=Si-Hemat`), seluruh data transaksi, dompet, tagihan, dan pengaturan tetap aman.
