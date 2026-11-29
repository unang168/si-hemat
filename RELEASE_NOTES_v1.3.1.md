# Si-Hemat v1.3.1 — Perbaikan Tombol AI, Optimasi 9Router OCR & Anti-Putus Saat Layar Mati

Rilis perbaikan & optimasi penting untuk kelancaran **Chat AI**, **Scan Struk**, dan **Import Mutasi PDF / Screenshot**.

## Apa yang Baru & Diperbaiki di v1.3.1

### 1. Perbaikan Tombol Hilang di Chat AI & Import Mutasi
- Memperbaiki *layout constraint* tema tombol (`FilledButton` & `OutlinedButton`) yang sebelumnya menggunakan lebar tak terbatas (`Size.fromHeight(52)`) sehingga menyebabkan baris tombol **`Suara` + `Buat Draft Transaksi`** di **Catat via Chat AI** dan baris tombol **`Dari Galeri (1–10)` + `Foto`** di **Import Mutasi** tidak tampil pada build rilis.
- Kini seluruh tombol tampil rapi dan proporsional di mode Gelap maupun Terang, termasuk pada layar HP berukuran ringkas (`360dp`).

### 2. Optimasi Kecepatan & Ketahanan OCR 9Router
- **SSE Streaming Keep-Alive (`stream: true`):** Koneksi ke 9Router kini menggunakan *Server-Sent Events streaming* (dengan *fallback* otomatis ke non-stream jika server tidak mendukung) agar koneksi mobile/NAT tidak mudah terputus di tengah proses OCR.
- **Timeout & Auto-Retry:** Batas waktu respons diperpanjang hingga 240 detik + 1x *auto-retry* otomatis untuk gangguan jaringan/timeout sementara.
- **Kompresi Gambar Lebih Ringkas:** Screenshot dan halaman PDF dikompresi optimal (`1200px`, JPEG kualitas `78–82`, PDF `140 DPI`) sehingga ukuran payload lebih ringan ~35–45% namun angka nominal tetap tajam terbaca AI.
- **Penyelamatan Hasil Parsial Multi-Halaman:** Jika import PDF/multi-screenshot terhenti pada halaman ke-N (>1), transaksi dari halaman 1 sampai N-1 tetap diselamatkan dan dapat langsung direview & disimpan.
- **Tips Pengaturan 9Router:** Pilih model/combo Vision cepat bertipe **Flash / Low** (hindari model thinking `xhigh`) untuk pembacaan mutasi 4–6 detik per gambar.

### 3. Proses Tetap Jalan Saat Layar Mati + Layar Otomatis Tetap Menyala
- **Keep Screen On:** Saat proses **Import Mutasi** atau **Scan Struk** berjalan, layar HP otomatis dijaga tetap menyala (*FLAG_KEEP_SCREEN_ON*) agar pengguna tidak perlu mengetuk layar berulang kali.
- **Android Foreground Service (`dataSync`) + Partial WakeLock:** Meski pengguna mematikan layar secara manual (tekan tombol power) atau berpindah aplikasi sebentar, proses ekstraksi PDF/gambar tetap berjalan di latar belakang dengan notifikasi progres langsung hingga selesai.

## Cara Update (Data Aman!)
Install langsung **`Si-Hemat-v1.3.1-arm64-v8a.apk`** di atas versi sebelumnya (`v1.0.x` – `v1.3.0`). Karena ditandatangani dengan *release keystore* permanen yang sama (`CN=Si-Hemat`), seluruh data transaksi, dompet, tagihan, dan pengaturan AI tetap aman tanpa perlu install ulang.
