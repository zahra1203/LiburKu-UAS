# LiburKu

Aplikasi informasi hari libur publik berbasis Flutter. Pengguna dapat memilih negara dan tahun, lalu aplikasi mengambil data hari libur dari API Nager.Date dan menampilkannya dalam bentuk daftar dan halaman detail.

Project ini dibuat untuk Ujian Akhir Semester (pengembangan dari UTS) mata kuliah Pemrograman Mobile.

- **Nama**: Fatimah Habibah Az-Zahra
- **NIM**: 240605110007
- **Kelas**: A
- **Dosen Pengampu**: A'la Syauqi, M.Kom
- **Jurusan**: Teknik Informatika, UIN Maulana Malik Ibrahim Malang

## Fitur

- Daftar hari libur publik dari API (tanggal, nama lokal, nama Inggris, hari)
- Pilihan negara sesuai data API
- Pilihan tahun: tahun sebelumnya, tahun berjalan, dan tahun berikutnya
- Pencarian hari libur berdasarkan nama lokal atau nama bahasa Inggris
- Halaman detail hari libur (tanggal lengkap, status, negara, cakupan, jenis)
- Penanda hari libur yang sudah lewat dan status "hari ini / sekian hari lagi / sekian hari yang lalu"
- Indikator loading, penanganan error, tombol **Coba lagi**, dan tombol muat ulang

## Fitur Baru pada UAS

- **Halaman Catatan Saya** (tombol catatan di AppBar) dan halaman detail catatan
- Tampilan kalender Minggu, Bulan, dan Tahun beserta pengaturannya
- Mode Kalender Dunia untuk membandingkan libur maksimal 4 negara
- Catatan per tanggal dengan pengingat, serta notifikasi hari libur
- Daftar negara dari API, filter akan datang/sudah lewat, dan mode offline (cache)

## Teknologi

- Flutter (Dart), Material 3
- Package [`http`](https://pub.dev/packages/http) untuk permintaan HTTP
- `table_calendar`, `shared_preferences`, `intl`, `flutter_local_notifications`, `timezone`, `flutter_timezone`
- Pemrograman asinkron dengan `async`/`await`, `Future`, dan `FutureBuilder`

## Sumber Data

Data diambil dari [Nager.Date](https://date.nager.at/) dengan endpoint:

```
https://date.nager.at/api/v3/PublicHolidays/{tahun}/{kodeNegara}
```

Contoh: `https://date.nager.at/api/v3/PublicHolidays/2026/ID`

## Struktur Kode

```
lib/
├── main.dart
├── models/    libur.dart, catatan.dart
├── pages/     home_page, detail_page, catatan_page, detail_catatan_page
└── services/  api_service, catatan_service, notif_service
```

## Cara Menjalankan

Prasyarat: [Flutter SDK](https://docs.flutter.dev/get-started/install) terpasang, serta emulator atau perangkat Android, dan koneksi internet.

```bash
git clone <URL repositori ini>
cd <nama folder>
flutter pub get
flutter run
```

## Pengujian

```bash
flutter analyze
flutter test
```

## Batasan

- Pilihan tahun terbatas pada tiga tahun
- Data hanya dapat dimuat saat perangkat terhubung ke internet untuk data yang belum pernah dimuat
