# Si-Hemat v1.5.0 — Panel Arsip Transaksi (Batas 7 Hari Configurable) & Multi-Select Edit/Hapus/Aktifkan Massal

Rilis peningkatan produktivitas untuk mengelola transaksi dalam jumlah banyak dengan cepat serta perlindungan ekstra terhadap penghapusan tidak sengaja.

## Apa yang Baru di v1.5.0

### 1. Panel Arsip Transaksi Terhapus (Batas Pemulihan Default 7 Hari — Bisa Diatur)
- **Akses Cepat:** Buka lewat ikon **Arsip** (dengan *badge* jumlah item yang bisa dipulihkan) di kanan atas tab **Riwayat Transaksi**, atau dari **Pengaturan & Keamanan → Arsip Transaksi Terhapus**.
- **Batas Waktu Pemulihan yang Dapat Diatur:** Default **7 hari**, dapat diubah lewat pilihan cepat (**3, 7, 14, 30 hari**) maupun **custom 1–365 hari** di **Pengaturan & Keamanan** atau langsung dari Panel Arsip.
- **Proteksi Kedaluwarsa Ketat:**
  - Transaksi yang masih berada di dalam batas waktu menampilkan sisa waktu (*countdown*, mis. `Sisa 5 hari 12 jam`) dan dapat langsung dikembalikan dengan tombol **`Aktifkan`** (baik satuan maupun **aktifkan massal** lewat mode multi-select).
  - Transaksi yang sudah melewati batas hari otomatis bertanda **`Kedaluwarsa (>7 hari) • Terkunci`** dan **tidak dapat diaktifkan kembali** (divalidasi baik di tampilan maupun di lapisan layanan database).
- **Filter & Pencarian Arsip:** Filter cepat `Semua`, `Bisa Dipulihkan`, `Kedaluwarsa`, dan kotak pencarian arsip.

### 2. Multi-Select Transaksi + Aksi Massal (Dompet, Tanggal, Hapus, Aktifkan)
- **Cara Masuk Mode Pilih Banyak:** Tekan lama (*long-press*) salah satu transaksi di **Riwayat Transaksi**, atau ketuk ikon **Checklist** di AppBar kanan atas. Anda juga bisa mengetuk judul tanggal harian untuk memilih semua transaksi pada hari itu sekaligus, atau ketuk **Pilih Semua**.
- **3 Aksi Massal di Riwayat Transaksi:**
  1. **Ganti Dompet Massal:** Pindahkan banyak transaksi sekaligus ke dompet lain; saldo dompet lama & baru serta visibilitas (`Keluarga` / `Pribadi`) otomatis terhitung ulang secara deterministik (dan aman melewatkan transfer yang dompet tujuannya sama).
  2. **Ganti Tanggal Massal:** Ubah tanggal banyak transaksi sekaligus melalui kalender (*Date Picker*) sambil mempertahankan jam transaksi masing-masing.
  3. **Hapus (Arsipkan) Massal:** Pindahkan banyak transaksi sekaligus ke **Panel Arsip** dengan tombol **Urungkan** langsung di SnackBar.
- **Aktifkan Massal di Panel Arsip:** Pilih beberapa transaksi arsip yang belum kedaluwarsa lalu ketuk **`Aktifkan Kembali (N Transaksi)`** untuk mengembalikan semuanya sekaligus.

## Cara Update (Data Aman!)
Install langsung **`Si-Hemat-v1.5.0-arm64-v8a.apk`** di atas versi sebelumnya (`v1.0.x` – `v1.4.0`). Ditandatangani dengan *release keystore* resmi yang sama (`CN=Si-Hemat`), seluruh data transaksi, dompet, tagihan, dan pengaturan tetap aman.
