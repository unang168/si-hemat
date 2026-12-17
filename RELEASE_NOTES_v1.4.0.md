# Si-Hemat v1.4.0 — Integrasi Hybrid Google Drive MCP (Excel / Sheets & PDF) + Jam Notifikasi Custom

Rilis fitur besar yang menghadirkan integrasi **Hybrid Google Drive MCP** untuk membuat laporan **Excel (`.xlsx`) / Google Sheets**, **PDF Analisa Cash Flow**, dan mengarsipkan **PDF Mutasi / Dokumen** langsung ke Google Drive Anda — plus pengaturan **Jam & Menit Notifikasi Custom (`HH:mm`)**.

## Apa yang Baru di v1.4.0

### 1. Integrasi Hybrid Google Drive & MCP (Tanpa Server Maupun Remote MCP)
- **Mode 1 — Google Apps Script MCP Bridge (Gratis, 2 Menit, Tanpa VPS & Tanpa Google Cloud Console):**
  - Cukup tekan **"Salin Script MCP"** di menu **Pengaturan → Google Drive & MCP**, tempel di `script.google.com`, lalu Deploy sebagai Web App.
  - Script menerapkan protokol **MCP JSON-RPC 2.0** (`initialize`, `tools/list`, `tools/call`: `upload_file`, `list_files`, `create_folder`) dan otomatis membuat subfolder rapi (`Si-Hemat/Laporan-Excel`, `Si-Hemat/Laporan-Cashflow`, `Si-Hemat/Mutasi`, `Si-Hemat/Backup`).
  - Mendukung konversi otomatis file `.xlsx` menjadi **Google Sheets native** (dengan *fallback* aman ke `.xlsx` jika Drive Advanced API belum diaktifkan).
- **Mode 2 — Remote MCP Server (Streamable HTTP / JSON-RPC 2.0):**
  - Mendukung server MCP eksternal (Docker/VPS, n8n MCP Server Trigger, dll.) lengkap dengan negosiasi `Mcp-Session-Id`, *Bearer Token*, pembacaan respons JSON & SSE (`text/event-stream`), auto-discovery `tools/list`, dan pemetaan parameter otomatis.

### 2. Generate Laporan Excel (`.xlsx`) 3-Sheet & PDF Analisa Cash Flow
- **Workbook Excel `.xlsx` 3 Sheet** (tersedia untuk *export* lokal maupun *upload* langsung ke Google Drive):
  1. **`Ringkasan Cash Flow`**: KPI Pemasukan/Pengeluaran/Selisih/Saving Rate, Pengeluaran per Kategori (`=SUM`), Tren 6 Bulan, Saldo Dompet, dan narasi **Analisa AI**.
  2. **`Rincian Transaksi`**: Buku besar lengkap dengan kolom numerik terpisah (Pemasukan, Pengeluaran, Transfer) + rumus **`=SUM(...)`** aktif & *freeze header*.
  3. **`Anggaran & Tagihan`**: Realisasi anggaran bulanan dan status pelunasan tagihan rutin.
- **Laporan PDF Analisa Cash Flow Lengkap**: Kini memuat tren cash flow 6 bulan, saldo dompet, anggaran, tagihan, serta kotak **Analisa & Evaluasi Si-Hemat AI**.
- **Tombol 1-Klik & Perintah Chat/Suara AI:**
  - Di tab **Laporan**: tombol **Excel**, **PDF**, **CSV**, serta **Simpan Excel / PDF ke Google Drive (MCP)** (termasuk upload file PDF mutasi/dokumen lain).
  - Di **Import Mutasi**: tombol 1-klik **Arsipkan PDF Mutasi ke Google Drive** langsung ke folder `Si-Hemat/Mutasi`.
  - Di **Asisten AI Keuangan**: dukung perintah teks/suara (mis. *"Analisa cash flow bulan ini lalu generate laporan Excel & upload ke Google Drive"*) plus tombol cepat **`Excel -> Drive`** dan **`PDF -> Drive`** di setiap balasan AI.

### 3. Pengaturan Jam Notifikasi Tagihan Custom (`HH:mm`)
- Di **Pengaturan & Keamanan → Notifikasi Pengingat Tagihan → Jam Notifikasi (Custom)**, Anda kini bebas mengatur **jam dan menit berapa saja** (format 24 jam, mis. `06:45`, `08:15`, `20:30`) melalui pemilih waktu (*Time Picker*), lengkap dengan chip pilihan cepat (`07:00`, `08:00`, `09:00`, `12:00`, `19:00`, `21:00`).
- Penjadwalan alarm H-2 & Hari-H dan tampilan jadwal berikutnya langsung menyesuaikan tepat hingga menit pilihan Anda.

## Cara Update (Data Aman!)
Install langsung **`Si-Hemat-v1.4.0-arm64-v8a.apk`** di atas versi sebelumnya (`v1.0.x` – `v1.3.1`). Ditandatangani dengan *release keystore* resmi yang sama (`CN=Si-Hemat`), seluruh data transaksi, dompet, tagihan, dan pengaturan tetap aman.
