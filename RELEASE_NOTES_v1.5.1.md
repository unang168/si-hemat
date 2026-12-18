# Si-Hemat v1.5.1 — Fix Sinkronisasi Transfer Masuk/Keluar Lintas Dompet (Pribadi ↔ Keluarga) & Tombol Sync Penuh

Rilis perbaikan penting untuk sinkronisasi Wi-Fi antar perangkat keluarga agar seluruh aliran dana masuk maupun keluar pada **Dompet Keluarga** tersinkronisasi 100% akurat tanpa mengorbankan privasi Dompet Pribadi.

## Perbaikan Utama di v1.5.1

### 1. Fix Transaksi Masuk dari Transfer Dompet Pribadi → Dompet Keluarga Tidak Ter-Sync
- **Akar Masalah Sebelumnya:** Transfer dari **Dompet Pribadi → Dompet Keluarga** (atau sebaliknya) disimpan dengan visibilitas `personal` agar kunci dompet pribadi tidak bocor ke HP pasangan. Akibatnya, saat Wi-Fi Sync, hanya pengeluaran langsung pada Dompet Keluarga yang tersinkronisasi, sementara dana masuk dari transfer dompet pribadi tidak ikut terkirim sehingga saldo Dompet Keluarga di HP pasangan menjadi minus/tidak cocok.
- **Solusi Privasi-Aman di v1.5.1:**
  - Transfer **Dompet Pribadi → Dompet Keluarga** kini otomatis diproyeksikan saat Wi-Fi Sync sebagai **Pemasukan Keluarga** pada dompet keluarga tujuan (`Transfer Masuk dari <Anggota>`) tanpa pernah mengirim ID maupun nama Dompet Pribadi.
  - Transfer **Dompet Keluarga → Dompet Pribadi** juga otomatis diproyeksikan sebagai **Pengeluaran Keluarga** dari dompet keluarga asal (`Transfer Keluar ke <Anggota>`).
  - Transfer **Pribadi → Pribadi**, dompet pribadi, serta pemasukan/pengeluaran pribadi tetap **100% privat** dan tidak pernah meninggalkan perangkat pemilik.
  - **Proteksi Balik (*Round-Trip Protection*):** Saat HP pasangan melakukan sync balik, transfer asli 2-dompet milik pengirim tetap aman dan tidak pernah tertimpa.
  - Penghapusan (*soft-delete*) maupun pengaktifan kembali dari Panel Arsip pada transfer lintas dompet otomatis tersinkronisasi ke HP pasangan.

### 2. Pemulihan Otomatis (*Self-Healing*) + Opsi **Sync Penuh**
- **Otomatis Pulih di Sync Berikutnya:** Perangkat yang sebelumnya sudah pernah melakukan sync pada `v1.5.0` akan otomatis menerima transfer masuk lintas dompet yang sempat terlewat cukup dengan menekan **Sync Cepat** satu kali setelah update ke `v1.5.1`.
- **Tombol Baru `Sync Penuh`:** Tersedia langsung pada kartu perangkat terdeteksi maupun di dialog **IP Manual** untuk mengirim & mengambil ulang seluruh data keluarga jika diperlukan (misalnya mengatasi perbedaan jam HP atau setelah restore backup).
- **Jendela Toleransi Jam (*Clock Skew*):** Ditingkatkan menjadi 5 menit agar sinkronisasi delta tetap aman meski jam antar HP sedikit berbeda.

### 3. Konsistensi Tampilan Keluarga & Perubahan Visibilitas Dompet
- **Tampilan `Keluarga` di HP Pengirim:** Filter **Keluarga** pada Riwayat Transaksi dan Arsip kini ikut menampilkan transfer lintas dompet yang menyentuh Dompet Keluarga dengan label **`Sync ke Keluarga`**.
- **Edit Visibilitas Dompet (`Pribadi ↔ Keluarga`):** Mengubah status dompet dari Pribadi ke Keluarga (atau sebaliknya) kini otomatis memperbarui visibilitas transaksi di dompet tersebut agar langsung konsisten saat sync.

## Cara Update (Data Aman!)
1. Install langsung **`Si-Hemat-v1.5.1-arm64-v8a.apk`** di atas versi sebelumnya (`v1.0.x` – `v1.5.0`) pada **kedua HP keluarga** (ditandatangani dengan *release keystore* resmi `CN=Si-Hemat`, seluruh data tetap aman).
2. Buka **Sync Keluarga (Wi-Fi)** pada kedua HP, lalu ketuk **Sync Cepat** (atau **Sync Penuh**) satu kali — seluruh saldo dan transaksi masuk pada Dompet Keluarga akan langsung cocok.
