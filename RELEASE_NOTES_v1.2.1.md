## Si-Hemat v1.2.1 — Perbaikan Tampilan Bottom Sheet Menu Catat & Import Mutasi

Perbaikan cepat tata letak bottom sheet **Catat Transaksi Cepat** agar item **Import Mutasi Rekening (PDF / Gambar)** tampil penuh dan mudah diklik di semua ukuran layar HP. Dapat langsung di-install di atas versi sebelumnya tanpa kehilangan data.

### Yang Diperbaiki
- **Bottom Sheet "Catat Transaksi Cepat" Penuh & Bisa Di-scroll:** Mengaktifkan `isScrollControlled: true`, membungkus konten dalam `SingleChildScrollView`, serta merapikan kerapatan item sehingga seluruh 5 opsi termasuk **Import Mutasi Rekening (PDF / Gambar)** tampil utuh di atas navigation bar Android dan tetap bisa di-scroll pada font besar.
- **Perbaikan Serupa pada Sheet Tanggal Gajian:** Menambahkan `isScrollControlled: true` & `SingleChildScrollView` agar tidak terpotong di layar kecil.

### File Unduhan
- **`Si-Hemat-v1.2.1-arm64-v8a.apk`** — Untuk HP Android 64-bit & emulator Apple Silicon (`arm64-v8a`).
- **`SHA256SUMS.txt`** — Checksum SHA-256 verifikasi file APK.
