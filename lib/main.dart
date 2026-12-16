import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:http/http.dart' as http;
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:table_calendar/table_calendar.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'pages/catatan_page.dart';

// ============================================================
// LiburKu - Progres 4: tampilan Minggu / Bulan / Tahun, pengaturan
// kalender, catatan + bel pengingat, Kalender Dunia 'Hari kerja bersama'
// Tampilan Tahun (gaya kalender HP): tekan kotak bulan -> buka tampilan
// Bulan; tekan angka tanggal -> buka tampilan Bulan dengan tanggal itu
// sudah terpilih (detail libur + catatan muncul di sana).
// Tambahan progres 3:
//   - Mode KALENDER DUNIA: pilih beberapa negara (maks. 4) dan
//     lihat libur semuanya dalam satu kalender
//   - Notifikasi pop-up otomatis pada setiap hari libur pukul 00.00,
//     judulnya memakai nama hari libur, layar menyala saat terkunci
//     (fullScreenIntent), dan notifikasi bisa DITEKAN untuk membuka
//     halaman detail hari libur
//   - Tekan tanggal libur di kalender -> muncul pop-up (bottom sheet)
//     berisi nama libur dan tombol menuju halaman detail
// Fitur dari progres 2: kalender bulanan, nama negara Indonesia,
// cache offline (shared_preferences).
// Semua data hari libur murni berasal dari API Nager.Date.
// ============================================================

/// Kunci navigator supaya notifikasi bisa membuka halaman detail.
final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('id_ID', null); // nama bulan/hari Indonesia
  await NotifService.init(); // siapkan notifikasi lokal
  runApp(const LiburKuApp());
}

class LiburKuApp extends StatelessWidget {
  const LiburKuApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'LiburKu',
      navigatorKey: navigatorKey,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: Colors.teal,
      ),
      home: const HomePage(),
    );
  }
}

// ============================================================
// MODEL  (lib/models/libur.dart)
// ============================================================

const _namaHari = [
  'Senin', 'Selasa', 'Rabu', 'Kamis', 'Jumat', 'Sabtu', 'Minggu',
];
const _namaBulan = [
  'Januari', 'Februari', 'Maret', 'April', 'Mei', 'Juni',
  'Juli', 'Agustus', 'September', 'Oktober', 'November', 'Desember',
];
const _bulanPendek = [
  'JAN', 'FEB', 'MAR', 'APR', 'MEI', 'JUN',
  'JUL', 'AGU', 'SEP', 'OKT', 'NOV', 'DES',
];

String formatTanggal(DateTime d) =>
    '${_namaHari[d.weekday - 1]}, ${d.day} ${_namaBulan[d.month - 1]} ${d.year}';

class Libur {
  final String tanggal;
  final String namaLokal;
  final String nama;
  final String kodeNegara;
  final bool global;
  final List<String> jenis;

  const Libur({
    required this.tanggal,
    required this.namaLokal,
    required this.nama,
    required this.kodeNegara,
    required this.global,
    required this.jenis,
  });

  factory Libur.fromJson(Map<String, dynamic> json) {
    return Libur(
      tanggal: (json['date'] ?? '') as String,
      namaLokal: (json['localName'] ?? '-') as String,
      nama: (json['name'] ?? '-') as String,
      kodeNegara: (json['countryCode'] ?? '') as String,
      global: (json['global'] ?? true) as bool,
      jenis: ((json['types'] ?? <dynamic>[]) as List)
          .map((e) => e.toString())
          .toList(),
    );
  }

  /// Dipakai untuk membawa data libur di dalam notifikasi.
  Map<String, dynamic> toJson() => {
    'date': tanggal,
    'localName': namaLokal,
    'name': nama,
    'countryCode': kodeNegara,
    'global': global,
    'types': jenis,
  };

  DateTime? get date => DateTime.tryParse(tanggal);

  String get hari {
    final d = date;
    return d == null ? '-' : _namaHari[d.weekday - 1];
  }

  String get angkaTanggal {
    final d = date;
    return d == null ? '-' : d.day.toString();
  }

  String get bulanPendek {
    final d = date;
    return d == null ? '' : _bulanPendek[d.month - 1];
  }

  String get tanggalLengkap {
    final d = date;
    return d == null ? tanggal : formatTanggal(d);
  }

  /// Selisih hari dari hari ini (tanpa jam). Negatif = sudah lewat.
  int get selisihHari {
    final d = date;
    if (d == null) return 0;
    final now = DateTime.now();
    final today = DateTime.utc(now.year, now.month, now.day);
    final target = DateTime.utc(d.year, d.month, d.day);
    return target.difference(today).inDays;
  }

  bool get sudahLewat => selisihHari < 0;

  String get status {
    final s = selisihHari;
    if (s == 0) return 'Hari ini';
    if (s > 0) return '$s hari lagi';
    return '${-s} hari yang lalu';
  }
}

// ============================================================
// CATATAN  (lib/models/catatan.dart + lib/services/catatan_service.dart)
// ============================================================

/// Warna penanda catatan di kalender (oranye, beda dari warna negara).
const Color _warnaCatatan = Color(0xFFFB8C00);

String kunciTanggal(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}';

class Catatan {
  final int id;
  final String tanggal; // yyyy-MM-dd
  final String teks;
  final String kode; // kode negara, atau 'ALL' = semua negara
  final int? jam; // null = tanpa pengingat
  final int? menit;

  const Catatan({
    required this.id,
    required this.tanggal,
    required this.teks,
    required this.kode,
    this.jam,
    this.menit,
  });

  factory Catatan.fromJson(Map<String, dynamic> j) => Catatan(
    id: j['id'] as int,
    tanggal: j['tanggal'] as String,
    teks: j['teks'] as String,
    kode: (j['kode'] ?? 'ALL') as String,
    jam: j['jam'] as int?,
    menit: j['menit'] as int?,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'tanggal': tanggal,
    'teks': teks,
    'kode': kode,
    'jam': jam,
    'menit': menit,
  };

  Catatan denganId(int baru) => Catatan(
    id: baru,
    tanggal: tanggal,
    teks: teks,
    kode: kode,
    jam: jam,
    menit: menit,
  );

  DateTime? get date => DateTime.tryParse(tanggal);

  Catatan denganPengingat(int? j, int? m) => Catatan(
    id: id,
    tanggal: tanggal,
    teks: teks,
    kode: kode,
    jam: j,
    menit: m,
  );

  bool get adaPengingat => jam != null && menit != null;

  String get labelJam => adaPengingat
      ? '${jam!.toString().padLeft(2, '0')}.${menit!.toString().padLeft(2, '0')}'
      : '';
}

class CatatanService {
  static const _key = 'catatan_v1';
  static const _keyId = 'catatan_id_terakhir';

  static Future<List<Catatan>> muat() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return [];
    try {
      return (jsonDecode(raw) as List)
          .map((e) => Catatan.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> simpan(List<Catatan> daftar) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      jsonEncode(daftar.map((c) => c.toJson()).toList()),
    );
  }

  static Future<int> idBaru() async {
    final prefs = await SharedPreferences.getInstance();
    final id = (prefs.getInt(_keyId) ?? 0) + 1;
    await prefs.setInt(_keyId, id);
    return id;
  }
}

// ============================================================
// SERVICE  (lib/services/api_service.dart)
// ============================================================

class HasilLibur {
  final List<Libur> data;
  final bool dariCache; // true = data dari penyimpanan lokal (offline)
  HasilLibur(this.data, this.dariCache);
}

class LiburNegara {
  final String kode;
  final Libur libur;
  const LiburNegara(this.kode, this.libur);
}

class HasilDunia {
  final Map<String, List<Libur>> data;
  final List<String> gagal;
  HasilDunia(this.data, this.gagal);
}

class ApiService {
  static const _base = 'https://date.nager.at/api/v3';

  // ---------- Hari libur ----------

  /// Ambil dari API. Jika gagal, pakai data tersimpan (cache) bila ada.
  Future<HasilLibur> ambilLibur(int tahun, String kodeNegara) async {
    final prefs = await SharedPreferences.getInstance();
    final key = 'libur_${tahun}_$kodeNegara';

    try {
      final raw = await _fetchLiburRaw(tahun, kodeNegara);
      await prefs.setString(key, raw); // simpan untuk mode offline
      return HasilLibur(_urutkan(_parseLibur(raw)), false);
    } catch (e) {
      final cache = prefs.getString(key);
      if (cache != null) {
        return HasilLibur(_urutkan(_parseLibur(cache)), true);
      }
      rethrow;
    }
  }

  Future<String> _fetchLiburRaw(int tahun, String kodeNegara) async {
    final uri = Uri.parse('$_base/PublicHolidays/$tahun/$kodeNegara');

    final response = await http
        .get(uri, headers: {'Accept': 'application/json'})
        .timeout(const Duration(seconds: 20));

    final body = utf8.decode(response.bodyBytes);
    debugPrint('URL: $uri');
    debugPrint('STATUS: ${response.statusCode}');

    if (response.statusCode == 404) {
      throw Exception('Data tidak tersedia untuk negara/tahun ini (kode 404)');
    }
    if (response.statusCode != 200) {
      throw Exception('Gagal memuat data (kode ${response.statusCode})');
    }
    if (body.trim().isEmpty) return '[]';
    if (jsonDecode(body) is! List) {
      throw Exception('Format respons API tidak dikenali');
    }
    return body;
  }

  List<Libur> _parseLibur(String raw) {
    final decoded = jsonDecode(raw) as List;
    return decoded
        .map((item) => Libur.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  List<Libur> _urutkan(List<Libur> data) {
    final hasil = List<Libur>.of(data);
    hasil.sort((a, b) => a.tanggal.compareTo(b.tanggal));
    return hasil;
  }

  // ---------- Daftar negara ----------

  Future<Map<String, String>> ambilNegara() async {
    final prefs = await SharedPreferences.getInstance();

    try {
      final uri = Uri.parse('$_base/AvailableCountries');
      final response = await http
          .get(uri, headers: {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 20));

      if (response.statusCode != 200) {
        throw Exception(
            'Gagal memuat daftar negara (kode ${response.statusCode})');
      }
      final raw = utf8.decode(response.bodyBytes);
      final hasil = _parseNegara(raw);
      await prefs.setString('daftar_negara', raw);
      return hasil;
    } catch (e) {
      final cache = prefs.getString('daftar_negara');
      if (cache != null) return _parseNegara(cache);
      rethrow;
    }
  }

  Map<String, String> _parseNegara(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! List) {
      throw Exception('Format respons API tidak dikenali');
    }
    return {
      for (final item in decoded)
        item['countryCode'] as String: item['name'] as String,
    };
  }
}

// ============================================================
// NOTIFIKASI  (lib/services/notif_service.dart)
// ============================================================

class NotifService {
  static final FlutterLocalNotificationsPlugin _plugin =
  FlutterLocalNotificationsPlugin();

  /// Jam notifikasi muncul pada hari libur (waktu perangkat).
  /// 0:00 = tepat tengah malam saat hari libur tiba.
  /// Bisa diubah lewat Pengaturan kalender (disimpan di shared_preferences).
  static int jam = 0;
  static int menit = 0;

  static Future<void> aturJam(int j, int m) async {
    jam = j;
    menit = m;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('jam_libur', j);
    await prefs.setInt('menit_libur', m);
  }

  static String get labelWaktu =>
      '${jam.toString().padLeft(2, '0')}.${menit.toString().padLeft(2, '0')}';

  /// Id channel baru supaya pengaturan channel lama tidak terpakai.
  static const NotificationDetails _detail = NotificationDetails(
    android: AndroidNotificationDetails(
      'pengingat_libur_v2',
      'Pengingat Hari Libur',
      channelDescription: 'Notifikasi saat hari libur tiba',
      importance: Importance.max, // pop-up melayang saat layar menyala
      priority: Priority.high,
      fullScreenIntent: true, // layar menyala saat HP terkunci
      category: AndroidNotificationCategory.alarm,
      visibility: NotificationVisibility.public,
    ),
  );

  /// Notifikasi catatan: tanpa fullScreenIntent supaya tidak menyalakan layar penuh.
  static const NotificationDetails _detailCatatan = NotificationDetails(
    android: AndroidNotificationDetails(
      'pengingat_catatan',
      'Pengingat Catatan',
      channelDescription: 'Notifikasi untuk catatan pengguna',
      importance: Importance.max,
      priority: Priority.high,
      visibility: NotificationVisibility.public,
    ),
  );

  static AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();

  // payload notifikasi yang membuka aplikasi dari keadaan tertutup
  static String? _payloadAwal;

  static Future<void> init() async {
    tzdata.initializeTimeZones();

    // set zona waktu lokal perangkat (tanpa ini tz.local = UTC)
    try {
      final info = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(info.identifier));
    } catch (e) {
      debugPrint('Gagal set timezone: $e');
      tz.setLocalLocation(tz.getLocation('Asia/Jakarta')); // cadangan
    }

    // jam pengingat hari libur yang tersimpan
    final prefs = await SharedPreferences.getInstance();
    jam = prefs.getInt('jam_libur') ?? 0;
    menit = prefs.getInt('menit_libur') ?? 0;

    const settings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
    );
    await _plugin.initialize(
      settings: settings,
      onDidReceiveNotificationResponse: (r) => bukaDariPayload(r.payload),
    );

    // aplikasi dibuka dengan menekan notifikasi (aplikasi sebelumnya tertutup)
    final launch = await _plugin.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp ?? false) {
      _payloadAwal = launch?.notificationResponse?.payload;
    }
  }

  /// Dipanggil HomePage setelah tampil pertama kali.
  static void bukaPayloadAwal() {
    final p = _payloadAwal;
    _payloadAwal = null;
    if (p != null) bukaDariPayload(p);
  }

  /// Buka halaman detail dari data yang dibawa notifikasi.
  static void bukaDariPayload(String? payload) {
    if (payload == null || payload.isEmpty) return;
    try {
      final m = jsonDecode(payload) as Map<String, dynamic>;

      // notifikasi catatan -> buka halaman catatan
      if (m['catatan'] is Map<String, dynamic>) {
        final c = Catatan.fromJson(m['catatan'] as Map<String, dynamic>);
        final nama = (m['negara'] ?? 'Semua negara') as String;
        navigatorKey.currentState?.push(
          MaterialPageRoute(
            builder: (_) => DetailCatatanPage(catatan: c, namaNegara: nama),
          ),
        );
        return;
      }

      // notifikasi hari libur -> buka halaman detail libur
      final libur = Libur.fromJson(m['libur'] as Map<String, dynamic>);
      final namaNegara = (m['negara'] ?? libur.kodeNegara) as String;
      navigatorKey.currentState?.push(
        MaterialPageRoute(
          builder: (_) => DetailPage(libur: libur, namaNegara: namaNegara),
        ),
      );
    } catch (e) {
      debugPrint('Gagal membuka dari notifikasi: $e');
    }
  }

  static String _judul(String namaLibur) => '🎉 Hari ini libur: $namaLibur';
  static String _isi(DateTime d, String namaNegara) =>
      '${formatTanggal(d)} • $namaNegara';
  static String _payload(Libur l, String namaNegara) =>
      jsonEncode({'libur': l.toJson(), 'negara': namaNegara});

  static Future<void> mintaIzin() async {
    await _android?.requestNotificationsPermission();
    try {
      await _android?.requestExactAlarmsPermission();
    } catch (_) {}
  }

  static Future<AndroidScheduleMode> _mode() async {
    final boleh = await _android?.canScheduleExactNotifications() ?? false;
    return boleh
        ? AndroidScheduleMode.exactAllowWhileIdle
        : AndroidScheduleMode.inexactAllowWhileIdle;
  }

  /// Jadwalkan satu notifikasi untuk setiap tanggal libur yang
  /// belum lewat. Jadwal lama dibatalkan dulu supaya tidak dobel.
  static Future<void> jadwalkan(List<Libur> semua, String namaNegara) async {
    try {
      await mintaIzin();
      await _batalkanLibur(); // hanya notifikasi libur, catatan tidak ikut
      final mode = await _mode();
      final sekarang = DateTime.now();

      // gabungkan libur yang tanggalnya sama jadi satu notifikasi
      final perTanggal = <String, List<Libur>>{};
      for (final l in semua) {
        perTanggal.putIfAbsent(l.tanggal, () => []).add(l);
      }

      var id = 1; // id 0 dipakai untuk tes
      for (final e in perTanggal.entries) {
        final d = DateTime.tryParse(e.key);
        if (d == null) continue;

        final waktu = DateTime(d.year, d.month, d.day, jam, menit);
        if (!waktu.isAfter(sekarang)) continue; // sudah lewat

        final nama = e.value.map((l) => l.namaLokal).toSet().join(', ');

        await _plugin.zonedSchedule(
          id: id++,
          title: _judul(nama),
          body: _isi(d, namaNegara),
          scheduledDate: tz.TZDateTime.from(waktu, tz.local),
          notificationDetails: _detail,
          androidScheduleMode: mode,
          payload: _payload(e.value.first, namaNegara),
        );
      }
    } catch (e) {
      debugPrint('Gagal menjadwalkan notifikasi: $e');
    }
  }

  /// Dipanggil saat tanggal libur ditekan di kalender: tampilkan
  /// notifikasi pop-up berisi nama libur. Notifikasi bisa ditekan
  /// untuk membuka halaman detail.
  static Future<void> tampilLiburTanggal(
      List<Libur> daftar, String namaNegara) async {
    if (daftar.isEmpty) return;
    final l = daftar.first;
    final d = l.date;
    if (d == null) return;
    try {
      await _android?.requestNotificationsPermission();
      final nama = daftar.map((x) => x.namaLokal).toSet().join(', ');
      await _plugin.show(
        id: 9000,
        title: '🎉 Libur: $nama',
        body: '${formatTanggal(d)} • $namaNegara • ${l.status}',
        notificationDetails: _detail,
        payload: _payload(l, namaNegara),
      );
    } catch (e) {
      debugPrint('Gagal menampilkan notifikasi tanggal: $e');
    }
  }

  /// Tes: tampilkan notifikasi dengan format asli (nama libur terdekat).
  static Future<void> tesSekarang(Libur? l, String namaNegara) async {
    await mintaIzin();
    final d = l?.date;
    final asli = l != null && d != null;
    await _plugin.show(
      id: 0,
      title: asli ? _judul(l.namaLokal) : 'Tes pengingat LiburKu',
      body: asli ? _isi(d, namaNegara) : 'Notifikasi berhasil muncul.',
      notificationDetails: _detail,
      payload: asli ? _payload(l, namaNegara) : null,
    );
  }

  /// Tes: jadwalkan notifikasi format asli beberapa detik lagi.
  static Future<void> tesDetik(int detik, Libur? l, String namaNegara) async {
    await mintaIzin();
    final mode = await _mode();
    final d = l?.date;
    final asli = l != null && d != null;
    await _plugin.zonedSchedule(
      id: 0,
      title: asli ? _judul(l.namaLokal) : 'Tes jadwal LiburKu',
      body: asli ? _isi(d, namaNegara) : 'Notifikasi terjadwal berhasil muncul.',
      scheduledDate: tz.TZDateTime.from(
        DateTime.now().add(Duration(seconds: detik)),
        tz.local,
      ),
      notificationDetails: _detail,
      androidScheduleMode: mode,
      payload: asli ? _payload(l, namaNegara) : null,
    );
  }

  // id 1..8999 = notifikasi libur, 100000+ = notifikasi catatan
  static const int _idCatatan = 100000;

  static Future<void> _batalkanLibur() async {
    final pending = await _plugin.pendingNotificationRequests();
    for (final p in pending) {
      if (p.id >= 1 && p.id < 9000) await _plugin.cancel(id: p.id);
    }
  }

  /// Jumlah pengingat HARI LIBUR yang terjadwal (catatan tidak dihitung).
  static Future<int> jumlahTerjadwal() async {
    final pending = await _plugin.pendingNotificationRequests();
    return pending.where((p) => p.id >= 1 && p.id < 9000).length;
  }

  /// Matikan pengingat hari libur (notifikasi catatan tetap jalan).
  static Future<void> batalkanSemua() => _batalkanLibur();

  // ---------- notifikasi catatan ----------

  static Future<void> batalkanCatatan(int id) async {
    try {
      await _plugin.cancel(id: _idCatatan + id);
    } catch (_) {}
  }

  /// Jadwalkan notifikasi untuk satu catatan (jika punya pengingat
  /// dan waktunya belum lewat). Jadwal lama catatan yang sama diganti.
  static Future<void> jadwalkanCatatan(Catatan c, String namaNegara) async {
    try {
      await batalkanCatatan(c.id);
      if (!c.adaPengingat) return;
      final d = c.date;
      if (d == null) return;

      final waktu = DateTime(d.year, d.month, d.day, c.jam!, c.menit!);
      final sekarang = DateTime.now();
      if (!waktu.isAfter(sekarang)) {
        // jam sama dengan menit sekarang (selisih < 1 menit): tampilkan langsung
        if (sekarang.difference(waktu).inSeconds < 60) {
          await mintaIzin();
          await _plugin.show(
            id: _idCatatan + c.id,
            title: '📝 ${c.teks}',
            body: '${formatTanggal(d)} • $namaNegara',
            notificationDetails: _detailCatatan,
            payload: jsonEncode({'catatan': c.toJson(), 'negara': namaNegara}),
          );
        }
        return;
      }

      await mintaIzin();
      final mode = await _mode();
      await _plugin.zonedSchedule(
        id: _idCatatan + c.id,
        title: '📝 ${c.teks}',
        body: '${formatTanggal(d)} • $namaNegara',
        scheduledDate: tz.TZDateTime.from(waktu, tz.local),
        notificationDetails: _detailCatatan,
        androidScheduleMode: mode,
        payload: jsonEncode({'catatan': c.toJson(), 'negara': namaNegara}),
      );
    } catch (e) {
      debugPrint('Gagal menjadwalkan catatan: $e');
    }
  }
}

// ============================================================
// HALAMAN UTAMA  (lib/pages/home_page.dart)
// ============================================================

/// Daftar bawaan jika API negara gagal dan belum ada cache.
const Map<String, String> _negaraBawaan = {
  'ID': 'Indonesia',
  'MY': 'Malaysia',
  'SG': 'Singapura',
  'JP': 'Jepang',
  'KR': 'Korea Selatan',
  'AU': 'Australia',
  'GB': 'Inggris',
  'US': 'Amerika Serikat',
  'DE': 'Jerman',
  'NL': 'Belanda',
};

/// Nama Indonesia untuk negara yang umum. Negara lain memakai nama API.
const Map<String, String> _namaIndonesia = {
  ..._negaraBawaan,
  'FR': 'Prancis',
  'IT': 'Italia',
  'ES': 'Spanyol',
  'PT': 'Portugal',
  'CA': 'Kanada',
  'BR': 'Brasil',
  'AR': 'Argentina',
  'MX': 'Meksiko',
  'CN': 'Tiongkok',
  'IN': 'India',
  'TH': 'Thailand',
  'VN': 'Vietnam',
  'PH': 'Filipina',
  'NZ': 'Selandia Baru',
  'RU': 'Rusia',
  'TR': 'Turki',
  'EG': 'Mesir',
  'ZA': 'Afrika Selatan',
  'CH': 'Swiss',
  'AT': 'Austria',
  'BE': 'Belgia',
  'SE': 'Swedia',
  'NO': 'Norwegia',
  'DK': 'Denmark',
  'FI': 'Finlandia',
  'PL': 'Polandia',
  'GR': 'Yunani',
  'IE': 'Irlandia',
  'HK': 'Hong Kong',
};

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final ApiService _api = ApiService();
  final TextEditingController _cariCtrl = TextEditingController();

  Map<String, String> _negara = Map.of(_negaraBawaan);
  String _kode = 'ID';
  late int _tahun;
  late Future<HasilLibur> _future;

  // mode daftar
  String _query = '';
  String _filter = 'semua'; // semua | mendatang | lewat

  // mode kalender
  int _mode = 0; // 0 = Kalender, 1 = Daftar, 2 = Dunia

  // mode dunia (beberapa negara sekaligus)
  static const int _maksNegaraDunia = 4;
  static const List<Color> _paletDunia = [
    Color(0xFFE53935),
    Color(0xFF1E88E5),
    Color(0xFF43A047),
    Color(0xFF8E24AA),
  ];
  final List<String> _negaraDunia = ['ID', 'JP', 'DE'];
  Future<HasilDunia>? _futureDunia;
  late DateTime _fokus;
  DateTime? _terpilih;

  // pengingat (notifikasi)
  bool _pengingat = true;

  // catatan pengguna (dipakai di mode Kalender dan Dunia)
  List<Catatan> _catatan = [];

  // pengaturan kalender
  int _tampilan = 1; // 0 = Minggu, 1 = Bulan, 2 = Tahun
  bool _awalSenin = true; // hari pertama dalam seminggu
  bool _tandaiAkhirPekan = true;
  bool _nasionalSaja = false; // sembunyikan libur regional

  // data tahun lain (untuk minggu yang melewati pergantian tahun)
  final Map<String, List<Libur>> _liburLain = {};

  @override
  void initState() {
    super.initState();
    _tahun = DateTime.now().year;
    _fokus = DateTime.now();
    _future = _muat();
    _loadNegara();
    _loadPengingat();
    _loadCatatan();
    _loadPengaturan();
    // jika aplikasi dibuka lewat notifikasi, langsung buka detail libur
    WidgetsBinding.instance
        .addPostFrameCallback((_) => NotifService.bukaPayloadAwal());
  }

  @override
  void dispose() {
    _cariCtrl.dispose();
    super.dispose();
  }

  void _reload() {
    setState(() {
      _liburLain.clear();
      _future = _muat();
      if (_mode == 2) _futureDunia = _muatDunia();
    });
  }

  // ---------- Mode dunia ----------

  Color _warnaNegara(String kode) {
    final i = _negaraDunia.indexOf(kode);
    return _paletDunia[(i < 0 ? 0 : i) % _paletDunia.length];
  }

  Future<HasilDunia> _muatDunia() async {
    final daftar = List<String>.of(_negaraDunia);
    final data = <String, List<Libur>>{};
    final gagal = <String>[];

    await Future.wait(daftar.map((k) async {
      try {
        final h = await _api.ambilLibur(_tahun, k);
        data[k] = h.data;
      } catch (_) {
        gagal.add(k);
      }
    }));

    return HasilDunia(data, gagal);
  }

  void _reloadDunia() {
    setState(() => _futureDunia = _muatDunia());
  }

  /// Ambil data libur, lalu (jika pengingat aktif) jadwalkan notifikasi
  /// di latar belakang supaya daftar tidak menunggu proses notifikasi.
  Future<HasilLibur> _muat() async {
    final hasil = await _api.ambilLibur(_tahun, _kode);
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('pengingat') ?? true) {
      unawaited(_jadwalkanPengingat(hasil));
    }
    return hasil;
  }

  /// Jadwalkan semua libur yang akan datang untuk negara terpilih
  /// (tahun ini dan tahun depan).
  Future<void> _jadwalkanPengingat(HasilLibur hasil) async {
    final tahunIni = DateTime.now().year;
    final semua = <Libur>[];
    for (final t in {tahunIni, tahunIni + 1}) {
      try {
        final h = t == _tahun ? hasil : await _api.ambilLibur(t, _kode);
        semua.addAll(_saring(h.data));
      } catch (_) {
        // tahun ini gagal dimuat: lewati saja
      }
    }
    await NotifService.jadwalkan(semua, _negara[_kode] ?? _kode);
  }

  Future<void> _loadPengingat() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() => _pengingat = prefs.getBool('pengingat') ?? true);
  }

  /// Libur terdekat di negara terpilih, dipakai untuk tombol tes.
  Future<Libur?> _liburUntukTes() async {
    try {
      final h = await _future;
      return _liburBerikutnya(h.data);
    } catch (_) {
      return null;
    }
  }

  Future<void> _dialogPengingat() async {
    var jumlah = await NotifService.jumlahTerjadwal();
    if (!mounted) return;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialog) => AlertDialog(
          title: const Text('Pengingat hari libur'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Aktifkan pengingat'),
                subtitle: Text(
                  'Pop-up muncul tepat pukul ${NotifService.labelWaktu} '
                      'saat hari libur tiba',
                ),
                value: _pengingat,
                onChanged: (v) async {
                  final prefs = await SharedPreferences.getInstance();
                  await prefs.setBool('pengingat', v);
                  setState(() => _pengingat = v);
                  setDialog(() {});
                  try {
                    if (v) {
                      await _jadwalkanPengingat(await _future);
                    } else {
                      await NotifService.batalkanSemua();
                    }
                  } catch (_) {}
                  jumlah = await NotifService.jumlahTerjadwal();
                  setDialog(() {});
                },
              ),
              Text('Pengingat terjadwal: $jumlah'),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () async {
                  final l = await _liburUntukTes();
                  await NotifService.tesSekarang(l, _negara[_kode] ?? _kode);
                },
                icon: const Icon(Icons.notifications_active),
                label: const Text('Tes notifikasi libur sekarang'),
              ),
              OutlinedButton.icon(
                onPressed: () async {
                  final l = await _liburUntukTes();
                  await NotifService.tesDetik(
                      10, l, _negara[_kode] ?? _kode);
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Notifikasi akan muncul 10 detik lagi'),
                    ),
                  );
                },
                icon: const Icon(Icons.timer),
                label: const Text('Tes jadwal 10 detik lagi'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Tutup'),
            ),
          ],
        ),
      ),
    );
  }

  void _gantiTahun(int t) {
    _tahun = t;
    final now = DateTime.now();
    _fokus = t == now.year ? now : DateTime(t, 1, 1);
    _terpilih = null;
    _reload();
  }

  Future<void> _loadNegara() async {
    try {
      final data = await _api.ambilNegara();
      if (!mounted) return;

      final gabung = {
        for (final e in data.entries) e.key: _namaIndonesia[e.key] ?? e.value,
      };
      final urut = gabung.entries.toList()
        ..sort((a, b) => a.value.compareTo(b.value));

      setState(() => _negara = {for (final e in urut) e.key: e.value});
    } catch (_) {
      // gagal & belum ada cache: tetap pakai daftar bawaan
    }
  }

  // ---------- Pengaturan kalender ----------

  StartingDayOfWeek get _awalPekan =>
      _awalSenin ? StartingDayOfWeek.monday : StartingDayOfWeek.sunday;

  List<Libur> _saring(List<Libur> data) =>
      _nasionalSaja ? data.where((l) => l.global).toList() : data;

  Future<void> _loadPengaturan() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _tampilan = prefs.getInt('set_tampilan') ?? 1;
      _awalSenin = prefs.getBool('set_awal_senin') ?? true;
      _tandaiAkhirPekan = prefs.getBool('set_akhir_pekan') ?? true;
      _nasionalSaja = prefs.getBool('set_nasional') ?? false;
    });
    if (_nasionalSaja) _reload();
  }

  Future<void> _simpanPengaturan() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('set_tampilan', _tampilan);
    await prefs.setBool('set_awal_senin', _awalSenin);
    await prefs.setBool('set_akhir_pekan', _tandaiAkhirPekan);
    await prefs.setBool('set_nasional', _nasionalSaja);
  }

  Future<void> _dialogPengaturan() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialog) => AlertDialog(
          title: const Text('Pengaturan kalender'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Hari pertama dalam seminggu',
                    style: Theme.of(ctx).textTheme.labelLarge),
                const SizedBox(height: 8),
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: true, label: Text('Senin')),
                    ButtonSegment(value: false, label: Text('Minggu')),
                  ],
                  selected: {_awalSenin},
                  onSelectionChanged: (sel) {
                    setState(() => _awalSenin = sel.first);
                    setDialog(() {});
                    _simpanPengaturan();
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Tandai akhir pekan'),
                  subtitle: const Text('Sabtu dan Minggu berwarna merah muda'),
                  value: _tandaiAkhirPekan,
                  onChanged: (v) {
                    setState(() => _tandaiAkhirPekan = v);
                    setDialog(() {});
                    _simpanPengaturan();
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Libur nasional saja'),
                  subtitle: const Text(
                      'Sembunyikan libur regional (khusus wilayah tertentu)'),
                  value: _nasionalSaja,
                  onChanged: (v) {
                    setState(() => _nasionalSaja = v);
                    setDialog(() {});
                    _simpanPengaturan();
                    _reload();
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.access_time),
                  title: const Text('Jam pengingat hari libur'),
                  subtitle: Text('Pukul ${NotifService.labelWaktu}'),
                  onTap: () async {
                    final t = await showTimePicker(
                      context: ctx,
                      initialTime: TimeOfDay(
                          hour: NotifService.jam, minute: NotifService.menit),
                    );
                    if (t == null) return;
                    await NotifService.aturJam(t.hour, t.minute);
                    setDialog(() {});
                    if (_pengingat) {
                      try {
                        await _jadwalkanPengingat(await _future);
                      } catch (_) {}
                    }
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Tutup'),
            ),
          ],
        ),
      ),
    );
  }

  /// Tekan tanggal di tampilan Minggu: pilih tanggal, dan jika
  /// tanggal itu libur, munculkan notifikasi pop-up berisi nama libur.
  void _tekanTanggal(
      DateTime selected, Map<DateTime, List<Libur>> events, String namaNegara) {
    final batal = isSameDay(_terpilih, selected);
    setState(() {
      _terpilih = batal ? null : selected;
      _fokus = selected;
    });
    final libur =
    events[DateTime.utc(selected.year, selected.month, selected.day)];
    if (!batal && libur != null && libur.isNotEmpty) {
      NotifService.tampilLiburTanggal(libur, namaNegara);
    }
  }

  /// Geser tampilan Minggu ke minggu sebelumnya (-1) / berikutnya (1).
  void _geserMinggu(int arah) {
    final baru = DateTime(_fokus.year, _fokus.month, _fokus.day + 7 * arah);
    final tahunIni = DateTime.now().year;
    if (baru.year < tahunIni - 1 || baru.year > tahunIni + 1) return;
    setState(() {
      _fokus = baru;
      _terpilih = null;
    });
    if (baru.year != _tahun) {
      _tahun = baru.year;
      _reload();
    }
  }

  /// Muat libur tahun lain (untuk minggu yang melewati pergantian tahun).
  void _pastikanTahun(int t) {
    final key = '${_kode}_$t';
    if (_liburLain.containsKey(key)) return;
    _liburLain[key] = [];
    unawaited(_api.ambilLibur(t, _kode).then((h) {
      if (!mounted) return;
      setState(() => _liburLain[key] = _saring(h.data));
    }).catchError((_) {}));
  }

  // ---------- Catatan ----------

  String _namaKodeCatatan(String kode) =>
      kode == 'ALL' ? 'Semua negara' : (_negara[kode] ?? kode);

  String _fmtJam(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}.${t.minute.toString().padLeft(2, '0')}';

  Future<void> _loadCatatan() async {
    final daftar = await CatatanService.muat();
    if (!mounted) return;
    setState(() => _catatan = daftar);
    // pastikan pengingat catatan yang akan datang tetap terjadwal
    for (final c in daftar) {
      if (c.adaPengingat) {
        unawaited(NotifService.jadwalkanCatatan(c, _namaKodeCatatan(c.kode)));
      }
    }
  }

  /// Catatan pada satu tanggal untuk negara yang sedang aktif
  /// (catatan 'Semua negara' selalu ikut).
  List<Catatan> _catatanUntuk(DateTime day, Set<String> aktif) {
    final k = kunciTanggal(day);
    return _catatan
        .where((c) => c.tanggal == k && (c.kode == 'ALL' || aktif.contains(c.kode)))
        .toList();
  }

  Future<void> _simpanCatatan(Catatan c) async {
    setState(() {
      final i = _catatan.indexWhere((x) => x.id == c.id);
      if (i >= 0) {
        _catatan[i] = c;
      } else {
        _catatan.add(c);
      }
    });
    await CatatanService.simpan(_catatan);
    await NotifService.jadwalkanCatatan(c, _namaKodeCatatan(c.kode));
  }

  Future<void> _hapusCatatan(Catatan c) async {
    setState(() => _catatan.removeWhere((x) => x.id == c.id));
    await CatatanService.simpan(_catatan);
    await NotifService.batalkanCatatan(c.id);
  }

  /// Bel di kartu catatan: nyalakan (jam 08.00) atau matikan pengingat.
  Future<void> _togglePengingat(Catatan c) async {
    if (c.adaPengingat) {
      await _simpanCatatan(c.denganPengingat(null, null));
      return;
    }
    final baru = c.denganPengingat(8, 0);
    await _simpanCatatan(baru);
    final d = baru.date;
    if (d != null &&
        !DateTime(d.year, d.month, d.day, 8, 0).isAfter(DateTime.now()) &&
        mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Jam 08.00 sudah lewat. Tekan catatan untuk memilih jam lain.'),
        ),
      );
    }
  }

  Future<void> _bukaFormCatatan({
    required DateTime tanggal,
    required List<String> pilihanKode,
    required String kodeAwal,
    Catatan? lama,
  }) async {
    final teksCtrl = TextEditingController(text: lama?.teks ?? '');
    var kode = lama?.kode ?? kodeAwal;
    var pengingat = lama?.adaPengingat ?? false;
    var waktu = TimeOfDay(hour: lama?.jam ?? 8, minute: lama?.menit ?? 0);

    final hasil = await showDialog<Catatan>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialog) => AlertDialog(
          title: Text(lama == null ? 'Tambah catatan' : 'Ubah catatan'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(formatTanggal(tanggal),
                    style: Theme.of(ctx).textTheme.labelLarge),
                const SizedBox(height: 12),
                TextField(
                  controller: teksCtrl,
                  autofocus: true,
                  minLines: 1,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Catatan',
                    hintText: 'Contoh: Rapat dengan klien Jepang',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                Text('Untuk negara',
                    style: Theme.of(ctx).textTheme.labelMedium),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final k in ['ALL', ...pilihanKode])
                      ChoiceChip(
                        label: Text(_namaKodeCatatan(k)),
                        selected: kode == k,
                        onSelected: (_) => setDialog(() => kode = k),
                      ),
                  ],
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Pengingat'),
                  subtitle: Text(pengingat
                      ? 'Notifikasi pukul ${_fmtJam(waktu)}'
                      : 'Tanpa notifikasi'),
                  value: pengingat,
                  onChanged: (v) => setDialog(() => pengingat = v),
                ),
                if (pengingat)
                  OutlinedButton.icon(
                    icon: const Icon(Icons.access_time),
                    label: Text('Pilih jam: ${_fmtJam(waktu)}'),
                    onPressed: () async {
                      final t = await showTimePicker(
                        context: ctx,
                        initialTime: waktu,
                      );
                      if (t != null) setDialog(() => waktu = t);
                    },
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () {
                final teks = teksCtrl.text.trim();
                if (teks.isEmpty) return;
                Navigator.pop(
                  ctx,
                  Catatan(
                    id: lama?.id ?? 0,
                    tanggal: kunciTanggal(tanggal),
                    teks: teks,
                    kode: kode,
                    jam: pengingat ? waktu.hour : null,
                    menit: pengingat ? waktu.minute : null,
                  ),
                );
              },
              child: const Text('Simpan'),
            ),
          ],
        ),
      ),
    );

    if (hasil == null || !mounted) return;
    final c = hasil.id == 0 ? hasil.denganId(await CatatanService.idBaru()) : hasil;
    await _simpanCatatan(c);
  }

  /// Bagian "Catatan" di bawah kalender (dipakai mode Kalender dan Dunia).
  Widget _bagianCatatan({
    required DateTime tanggal,
    required List<String> pilihanKode,
    required String kodeAwal,
    required Map<String, List<Libur>> liburHari,
  }) {
    final daftar = _catatanUntuk(tanggal, pilihanKode.toSet());

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: [
              Expanded(
                child: Text('Catatan',
                    style: Theme.of(context).textTheme.titleSmall),
              ),
              FilledButton.tonalIcon(
                onPressed: () => _bukaFormCatatan(
                  tanggal: tanggal,
                  pilihanKode: pilihanKode,
                  kodeAwal: kodeAwal,
                ),
                icon: const Icon(Icons.add),
                label: const Text('Tambah catatan'),
              ),
            ],
          ),
        ),
        if (daftar.isEmpty)
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text('Belum ada catatan di tanggal ini'),
          ),
        for (final c in daftar) _kartuCatatan(c, tanggal, pilihanKode, kodeAwal, liburHari),
      ],
    );
  }

  Widget _kartuCatatan(
      Catatan c,
      DateTime tanggal,
      List<String> pilihanKode,
      String kodeAwal,
      Map<String, List<Libur>> liburHari,
      ) {
    // peringatan: negara tujuan catatan ternyata libur di tanggal ini
    String? peringatan;
    if (c.kode != 'ALL') {
      final l = liburHari[c.kode];
      if (l != null && l.isNotEmpty) {
        peringatan =
        '${_namaKodeCatatan(c.kode)} libur: ${l.map((x) => x.namaLokal).toSet().join(', ')}';
      }
    }

    final info = '${_namaKodeCatatan(c.kode)} • '
        '${c.adaPengingat ? 'Pengingat ${c.labelJam}' : 'Tanpa pengingat'}';

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: ListTile(
        leading: const CircleAvatar(
          radius: 14,
          backgroundColor: _warnaCatatan,
          child: Icon(Icons.sticky_note_2, size: 16, color: Colors.white),
        ),
        title: Text(c.teks),
        subtitle: Text(
          peringatan == null ? info : '$info\n⚠ $peringatan',
        ),
        isThreeLine: peringatan != null,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: Icon(
                c.adaPengingat
                    ? Icons.notifications_active
                    : Icons.notifications_none,
                color: c.adaPengingat ? _warnaCatatan : null,
              ),
              tooltip: c.adaPengingat
                  ? 'Matikan pengingat ${c.labelJam}'
                  : 'Nyalakan pengingat 08.00',
              onPressed: () => _togglePengingat(c),
            ),
            IconButton(
              icon: const Icon(Icons.delete_outline),
              tooltip: 'Hapus catatan',
              onPressed: () => _hapusCatatan(c),
            ),
          ],
        ),
        onTap: () => _bukaFormCatatan(
          tanggal: tanggal,
          pilihanKode: pilihanKode,
          kodeAwal: kodeAwal,
          lama: c,
        ),
      ),
    );
  }

  Libur? _liburBerikutnya(List<Libur> semua) {
    final mendatang = semua.where((l) => l.selisihHari >= 0).toList()
      ..sort((a, b) => a.selisihHari.compareTo(b.selisihHari));
    return mendatang.isEmpty ? null : mendatang.first;
  }

  Map<DateTime, List<Libur>> _susunEvents(List<Libur> semua) {
    final m = <DateTime, List<Libur>>{};
    for (final l in semua) {
      final d = l.date;
      if (d == null) continue;
      m.putIfAbsent(DateTime.utc(d.year, d.month, d.day), () => []).add(l);
    }
    return m;
  }

  @override
  Widget build(BuildContext context) {
    final tahunSekarang = DateTime.now().year;
    final daftarTahun = [tahunSekarang - 1, tahunSekarang, tahunSekarang + 1];

    return Scaffold(
      appBar: AppBar(
        title: const Text('LiburKu'),
        actions: [
          IconButton(
            icon: const Icon(Icons.sticky_note_2_outlined),
            tooltip: 'Catatan saya',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => CatatanPage(negara: _negara)),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.tune),
            tooltip: 'Pengaturan kalender',
            onPressed: _dialogPengaturan,
          ),
          IconButton(
            icon: Icon(_pengingat
                ? Icons.notifications_active
                : Icons.notifications_off),
            tooltip: 'Pengingat hari libur',
            onPressed: _dialogPengingat,
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Muat ulang',
            onPressed: _reload,
          ),
        ],
      ),
      body: Column(
        children: [
          // ---------- Dropdown negara & tahun ----------
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Row(
              children: [
                if (_mode != 2) ...[
                  Expanded(
                    flex: 3,
                    child: InputDecorator(
                      decoration: const InputDecoration(
                        labelText: 'Negara',
                        border: OutlineInputBorder(),
                        contentPadding:
                        EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          isExpanded: true,
                          isDense: true,
                          value: _negara.containsKey(_kode) ? _kode : null,
                          items: _negara.entries
                              .map((e) => DropdownMenuItem(
                            value: e.key,
                            child: Text(e.value,
                                overflow: TextOverflow.ellipsis),
                          ))
                              .toList(),
                          onChanged: (v) {
                            if (v == null) return;
                            _kode = v;
                            _terpilih = null;
                            _reload();
                          },
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  flex: 2,
                  child: InputDecorator(
                    decoration: const InputDecoration(
                      labelText: 'Tahun',
                      border: OutlineInputBorder(),
                      contentPadding:
                      EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<int>(
                        isExpanded: true,
                        isDense: true,
                        value: _tahun,
                        items: daftarTahun
                            .map((t) => DropdownMenuItem(
                          value: t,
                          child: Text('$t'),
                        ))
                            .toList(),
                        onChanged: (v) {
                          if (v == null) return;
                          _gantiTahun(v);
                        },
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // ---------- Pilihan tampilan: Kalender / Daftar / Dunia ----------
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<int>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                    value: 0,
                    icon: Icon(Icons.calendar_month),
                    label: Text('Kalender'),
                  ),
                  ButtonSegment(
                    value: 1,
                    icon: Icon(Icons.list),
                    label: Text('Daftar'),
                  ),
                  ButtonSegment(
                    value: 2,
                    icon: Icon(Icons.public),
                    label: Text('Dunia'),
                  ),
                ],
                selected: {_mode},
                onSelectionChanged: (sel) {
                  setState(() {
                    _mode = sel.first;
                    _terpilih = null;
                    if (_mode == 2) _futureDunia = _muatDunia();
                  });
                },
              ),
            ),
          ),

          // ---------- Isi ----------
          Expanded(
            child: _mode == 2
                ? _tampilDunia()
                : FutureBuilder<HasilLibur>(
              future: _future,
              builder: (context, snapshot) {
                // 1. LOADING
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(),
                        SizedBox(height: 12),
                        Text('Memuat data...'),
                      ],
                    ),
                  );
                }

                // 2. ERROR
                if (snapshot.hasError) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.error_outline,
                              size: 56, color: Colors.red),
                          const SizedBox(height: 12),
                          const Text(
                            'Terjadi kesalahan saat mengambil data',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${snapshot.error}',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            onPressed: _reload,
                            icon: const Icon(Icons.refresh),
                            label: const Text('Coba lagi'),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                // 3. SUCCESS
                final hasil = snapshot.data!;
                final all = _saring(hasil.data);
                final berikutnya = _liburBerikutnya(all);

                return Column(
                  children: [
                    if (hasil.dariCache) _bannerOffline(),
                    if (berikutnya != null) _kartuBerikutnya(berikutnya),
                    Expanded(
                      child: _mode == 0
                          ? _tampilKalender(all)
                          : _tampilDaftar(all),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================
  // TAMPILAN KALENDER
  // ============================================================

  Widget _pilihTampilan() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: SizedBox(
        width: double.infinity,
        child: SegmentedButton<int>(
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          segments: const [
            ButtonSegment(
                value: 0, icon: Icon(Icons.view_week), label: Text('Minggu')),
            ButtonSegment(
                value: 1,
                icon: Icon(Icons.calendar_view_month),
                label: Text('Bulan')),
            ButtonSegment(
                value: 2, icon: Icon(Icons.grid_view), label: Text('Tahun')),
          ],
          selected: {_tampilan},
          onSelectionChanged: (sel) {
            setState(() {
              _tampilan = sel.first;
              _terpilih = null;
            });
            _simpanPengaturan();
          },
        ),
      ),
    );
  }

  Widget _tampilKalender(List<Libur> all) {
    return Column(
      children: [
        _pilihTampilan(),
        Expanded(
          child: switch (_tampilan) {
            0 => _tampilMinggu(all),
            2 => _tampilTahun(all),
            _ => _tampilBulan(all),
          },
        ),
      ],
    );
  }

  // ============================================================
  // TAMPILAN MINGGU
  // ============================================================

  DateTime _awalMinggu(DateTime d) {
    final selisih = _awalSenin ? d.weekday - 1 : d.weekday % 7;
    return DateTime(d.year, d.month, d.day - selisih);
  }

  Widget _tampilMinggu(List<Libur> all) {
    final mulai = _awalMinggu(_fokus);
    final akhir = DateTime(mulai.year, mulai.month, mulai.day + 6);
    final tahunMinggu = {mulai.year, akhir.year};
    for (final t in tahunMinggu) {
      if (t != _tahun) _pastikanTahun(t);
    }
    final semua = <Libur>[
      ...all,
      for (final t in tahunMinggu)
        if (t != _tahun) ...(_liburLain['${_kode}_$t'] ?? <Libur>[]),
    ];
    final events = _susunEvents(semua);
    final namaNegara = _negara[_kode] ?? _kode;
    final cs = Theme.of(context).colorScheme;
    final sekarang = DateTime.now();

    // ringkasan pengingat (bel) pada minggu ini
    var jumlahLibur = 0;
    var jumlahCatatan = 0;
    for (var i = 0; i < 7; i++) {
      final d = DateTime(mulai.year, mulai.month, mulai.day + i);
      final libur = events[DateTime.utc(d.year, d.month, d.day)] ?? [];
      final waktuLibur = DateTime(
          d.year, d.month, d.day, NotifService.jam, NotifService.menit);
      if (_pengingat && libur.isNotEmpty && waktuLibur.isAfter(sekarang)) {
        jumlahLibur++;
      }
      jumlahCatatan +=
          _catatanUntuk(d, {_kode}).where((c) => c.adaPengingat).length;
    }
    final total = jumlahLibur + jumlahCatatan;

    final judul = '${mulai.day} ${_bulanPendek[mulai.month - 1]} – '
        '${akhir.day} ${_bulanPendek[akhir.month - 1]} ${akhir.year}';

    return ListView(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
          child: Row(
            children: [
              IconButton(
                icon: const Icon(Icons.chevron_left),
                tooltip: 'Minggu sebelumnya',
                onPressed: () => _geserMinggu(-1),
              ),
              Expanded(
                child: Column(
                  children: [
                    Text(judul,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.titleSmall),
                    Text(namaNegara,
                        style: Theme.of(context).textTheme.labelSmall),
                  ],
                ),
              ),
              TextButton(
                onPressed: () {
                  final now = DateTime.now();
                  setState(() {
                    _fokus = now;
                    _terpilih = null;
                  });
                  if (now.year != _tahun) {
                    _tahun = now.year;
                    _reload();
                  }
                },
                child: const Text('Hari ini'),
              ),
              IconButton(
                icon: const Icon(Icons.chevron_right),
                tooltip: 'Minggu berikutnya',
                onPressed: () => _geserMinggu(1),
              ),
            ],
          ),
        ),
        Card(
          margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          color: cs.secondaryContainer,
          child: ListTile(
            dense: true,
            leading: Icon(
              total > 0
                  ? Icons.notifications_active
                  : Icons.notifications_none,
            ),
            title: Text(total > 0
                ? '$total pengingat minggu ini'
                : 'Tidak ada pengingat minggu ini'),
            subtitle: Text(
              '$jumlahLibur hari libur • $jumlahCatatan catatan',
            ),
          ),
        ),
        for (var i = 0; i < 7; i++)
          _kartuHari(DateTime(mulai.year, mulai.month, mulai.day + i), events,
              namaNegara),
        _sumberData(),
      ],
    );
  }

  Widget _kartuHari(
      DateTime d, Map<DateTime, List<Libur>> events, String namaNegara) {
    final cs = Theme.of(context).colorScheme;
    final libur = events[DateTime.utc(d.year, d.month, d.day)] ?? <Libur>[];
    final catatan = _catatanUntuk(d, {_kode});
    final hariIni = isSameDay(d, DateTime.now());
    final merah =
        libur.isNotEmpty || (_tandaiAkhirPekan && d.weekday >= 6);
    final adaBel = (_pengingat && libur.isNotEmpty) ||
        catatan.any((c) => c.adaPengingat);

    return Column(
      children: [
        Card(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: hariIni
                ? BorderSide(color: cs.primary, width: 2)
                : BorderSide.none,
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _tekanTanggal(d, events, namaNegara),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
              child: Row(
                children: [
                  Container(
                    width: 48,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    decoration: BoxDecoration(
                      color: libur.isNotEmpty
                          ? Colors.red.withValues(alpha: 0.12)
                          : cs.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _namaHari[d.weekday - 1].substring(0, 3),
                          style: TextStyle(
                            fontSize: 11,
                            color: merah ? Colors.red.shade400 : null,
                          ),
                        ),
                        Text(
                          '${d.day}',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                            color: merah ? Colors.red : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: libur.isEmpty
                        ? Text(
                      'Tidak ada hari libur',
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: Colors.grey),
                    )
                        : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final l in libur)
                          Text(
                            l.namaLokal,
                            style: const TextStyle(
                              color: Colors.red,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (adaBel)
                    const Icon(Icons.notifications_active,
                        size: 18, color: _warnaCatatan),
                  IconButton(
                    icon: const Icon(Icons.note_add_outlined),
                    tooltip: 'Tambah catatan',
                    onPressed: () => _bukaFormCatatan(
                      tanggal: d,
                      pilihanKode: [_kode],
                      kodeAwal: _kode,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        for (final c in catatan)
          _kartuCatatan(c, d, [_kode], _kode, {_kode: libur}),
      ],
    );
  }

  // ============================================================
  // TAMPILAN TAHUN (12 bulan sekaligus, gaya kalender HP)
  //   - tekan kotak bulan  -> tampilan Bulan (bulan itu)
  //   - tekan angka tanggal -> tampilan Bulan, tanggal itu terpilih
  // ============================================================

  Widget _tampilTahun(List<Libur> all) {
    final events = _susunEvents(all);
    final namaNegara = _negara[_kode] ?? _kode;

    return LayoutBuilder(
      builder: (context, box) {
        final lebar = (box.maxWidth - 32 - 8) / 2;
        return ListView(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text(
                '$namaNegara $_tahun • ${all.length} hari libur',
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                'Tekan bulan atau tanggal untuk membukanya.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var m = 1; m <= 12; m++)
                    SizedBox(
                      width: lebar,
                      child: _miniBulan(m, events, namaNegara),
                    ),
                ],
              ),
            ),
            _legenda(),
            _sumberData(),
          ],
        );
      },
    );
  }

  /// Dari tampilan Tahun: buka tampilan Bulan untuk bulan tertentu.
  void _bukaBulanDariTahun(int bulan) {
    final sekarang = DateTime.now();
    final bulanIni = sekarang.year == _tahun && sekarang.month == bulan;
    setState(() {
      _tampilan = 1;
      _fokus = bulanIni ? sekarang : DateTime(_tahun, bulan, 1);
      _terpilih = null;
    });
    _simpanPengaturan();
  }

  /// Dari tampilan Tahun: buka tampilan Bulan dengan tanggal terpilih.
  /// Jika tanggal itu libur, munculkan notifikasi pop-up nama libur
  /// (sama seperti menekan tanggal di tampilan Bulan).
  void _bukaTanggalDariTahun(
      DateTime d, Map<DateTime, List<Libur>> events, String namaNegara) {
    setState(() {
      _tampilan = 1;
      _fokus = d;
      _terpilih = d;
    });
    _simpanPengaturan();
    final libur = events[DateTime.utc(d.year, d.month, d.day)];
    if (libur != null && libur.isNotEmpty) {
      NotifService.tampilLiburTanggal(libur, namaNegara);
    }
  }

  Widget _miniBulan(
      int bulan, Map<DateTime, List<Libur>> events, String namaNegara) {
    final cs = Theme.of(context).colorScheme;
    final pertama = DateTime(_tahun, bulan, 1);
    final jumlahHari = DateTime(_tahun, bulan + 1, 0).day;
    final offset = _awalSenin ? pertama.weekday - 1 : pertama.weekday % 7;
    final baris = ((offset + jumlahHari) / 7).ceil();
    final inisial = _awalSenin
        ? const ['S', 'S', 'R', 'K', 'J', 'S', 'M']
        : const ['M', 'S', 'S', 'R', 'K', 'J', 'S'];
    final sekarang = DateTime.now();
    final bulanIni = sekarang.year == _tahun && sekarang.month == bulan;

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      // seluruh kotak bulan bisa ditekan -> buka tampilan Bulan
      child: InkWell(
        onTap: () => _bukaBulanDariTahun(bulan),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  _namaBulan[bulan - 1],
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: bulanIni ? cs.primary : null,
                  ),
                ),
              ),
              Row(
                children: [
                  for (final h in inisial)
                    Expanded(
                      child: Center(
                        child: Text(h,
                            style: const TextStyle(
                                fontSize: 10, color: Colors.grey)),
                      ),
                    ),
                ],
              ),
              for (var r = 0; r < baris; r++)
                Row(
                  children: [
                    for (var k = 0; k < 7; k++)
                      Expanded(
                        child: _selMini(r * 7 + k - offset + 1, jumlahHari,
                            bulan, events, namaNegara),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _selMini(int hari, int jumlahHari, int bulan,
      Map<DateTime, List<Libur>> events, String namaNegara) {
    if (hari < 1 || hari > jumlahHari) return const SizedBox(height: 26);

    final cs = Theme.of(context).colorScheme;
    final d = DateTime(_tahun, bulan, hari);
    final libur = events[DateTime.utc(_tahun, bulan, hari)] ?? <Libur>[];
    final adaCatatan = _catatanUntuk(d, {_kode}).isNotEmpty;
    final hariIni = isSameDay(d, DateTime.now());

    Color? warnaTeks;
    if (libur.isNotEmpty) {
      warnaTeks = Colors.red;
    } else if (_tandaiAkhirPekan && d.weekday >= 6) {
      warnaTeks = Colors.red.shade300;
    }

    // tekan angka tanggal -> tampilan Bulan dengan tanggal terpilih
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _bukaTanggalDariTahun(d, events, namaNegara),
      child: SizedBox(
        height: 26,
        child: Center(
          child: Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color:
              libur.isNotEmpty ? Colors.red.withValues(alpha: 0.12) : null,
              border: hariIni
                  ? Border.all(color: cs.primary, width: 1.5)
                  : null,
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Text(
                  '$hari',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: libur.isNotEmpty || hariIni
                        ? FontWeight.bold
                        : FontWeight.normal,
                    color: warnaTeks,
                  ),
                ),
                if (adaCatatan)
                  Positioned(
                    bottom: 1,
                    child: Container(
                      width: 4,
                      height: 4,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: _warnaCatatan,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ============================================================
  // TAMPILAN BULAN
  // ============================================================

  Widget _tampilBulan(List<Libur> all) {
    final events = _susunEvents(all);
    final cs = Theme.of(context).colorScheme;
    final namaNegara = _negara[_kode] ?? _kode;

    // Isi daftar di bawah kalender
    List<Libur> itemBawah;
    String judul;
    String pesanKosong;

    if (_terpilih != null) {
      final t = _terpilih!;
      itemBawah = events[DateTime.utc(t.year, t.month, t.day)] ?? [];
      judul = formatTanggal(t);
      pesanKosong = 'Tidak ada hari libur pada tanggal ini';
    } else {
      itemBawah = all.where((l) {
        final d = l.date;
        return d != null && d.year == _fokus.year && d.month == _fokus.month;
      }).toList();
      judul = 'Hari libur ${_namaBulan[_fokus.month - 1]} ${_fokus.year}';
      pesanKosong = 'Tidak ada hari libur bulan ini';
    }

    return ListView(
      children: [
        TableCalendar<Object>(
          locale: 'id_ID',
          firstDay: DateTime.utc(_tahun, 1, 1),
          lastDay: DateTime.utc(_tahun, 12, 31),
          focusedDay: _fokus,
          startingDayOfWeek: _awalPekan,
          calendarFormat: CalendarFormat.month,
          availableCalendarFormats: const {CalendarFormat.month: 'Bulan'},
          headerStyle: const HeaderStyle(
            formatButtonVisible: false,
            titleCentered: true,
          ),
          selectedDayPredicate: (d) => isSameDay(_terpilih, d),
          eventLoader: (day) {
            final key = DateTime.utc(day.year, day.month, day.day);
            return <Object>[
              ...(events[key] ?? <Libur>[]),
              ..._catatanUntuk(day, {_kode}),
            ];
          },
          holidayPredicate: (day) =>
              events.containsKey(DateTime.utc(day.year, day.month, day.day)),
          onDaySelected: (selected, focused) {
            // tekan tanggal yang sama lagi = batal pilih
            final batal = isSameDay(_terpilih, selected);
            setState(() {
              _terpilih = batal ? null : selected;
              _fokus = focused;
            });
            // tanggal libur: munculkan notifikasi pop-up berisi nama libur
            final libur = events[
            DateTime.utc(selected.year, selected.month, selected.day)];
            if (!batal && libur != null && libur.isNotEmpty) {
              NotifService.tampilLiburTanggal(libur, namaNegara);
            }
          },
          onPageChanged: (focused) {
            setState(() {
              _fokus = focused;
              _terpilih = null;
            });
          },
          calendarStyle: CalendarStyle(
            todayDecoration: BoxDecoration(
              color: cs.primary.withValues(alpha: 0.35),
              shape: BoxShape.circle,
            ),
            todayTextStyle: const TextStyle(fontWeight: FontWeight.bold),
            weekendTextStyle: _tandaiAkhirPekan
                ? TextStyle(color: Colors.red.shade300)
                : const TextStyle(),
            selectedDecoration: BoxDecoration(
              color: cs.primary,
              shape: BoxShape.circle,
            ),
            holidayDecoration: BoxDecoration(
              color: Colors.red.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            holidayTextStyle: const TextStyle(
              color: Colors.red,
              fontWeight: FontWeight.bold,
            ),
          ),
          calendarBuilders: CalendarBuilders<Object>(
            markerBuilder: (context, day, list) {
              if (list.isEmpty) return null;
              final jumlahLibur = list.whereType<Libur>().length;
              final adaCatatan = list.whereType<Catatan>().isNotEmpty;
              Widget titik(Color c) => Container(
                width: 6,
                height: 6,
                margin: const EdgeInsets.symmetric(horizontal: 1),
                decoration: BoxDecoration(shape: BoxShape.circle, color: c),
              );
              return Positioned(
                bottom: 4,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < jumlahLibur && i < 3; i++)
                      titik(Colors.red),
                    if (adaCatatan) titik(_warnaCatatan),
                  ],
                ),
              );
            },
          ),
        ),
        _legenda(),
        const Divider(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Text(
            judul,
            style: Theme.of(context).textTheme.titleSmall,
          ),
        ),
        if (itemBawah.isEmpty)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(pesanKosong),
          )
        else
          ...itemBawah.map((l) => _itemLibur(l, namaNegara)),
        if (_terpilih != null)
          _bagianCatatan(
            tanggal: _terpilih!,
            pilihanKode: [_kode],
            kodeAwal: _kode,
            liburHari: {_kode: itemBawah},
          ),
        _sumberData(),
      ],
    );
  }

  Widget _legenda() {
    Widget titik(Color c, String teks) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(shape: BoxShape.circle, color: c),
        ),
        const SizedBox(width: 4),
        Text(teks, style: Theme.of(context).textTheme.labelSmall),
      ],
    );

    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          titik(Colors.red, 'Hari libur'),
          const SizedBox(width: 16),
          titik(_warnaCatatan, 'Catatan'),
        ],
      ),
    );
  }

  // ============================================================
  // TAMPILAN DAFTAR (fitur progres 1: cari + filter)
  // ============================================================

  Widget _tampilDaftar(List<Libur> all) {
    final q = _query.toLowerCase();
    final namaNegara = _negara[_kode] ?? _kode;

    final list = all.where((l) {
      final cocokTeks = l.namaLokal.toLowerCase().contains(q) ||
          l.nama.toLowerCase().contains(q);

      final cocokFilter = switch (_filter) {
        'mendatang' => !l.sudahLewat,
        'lewat' => l.sudahLewat,
        _ => true,
      };

      return cocokTeks && cocokFilter;
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: TextField(
            controller: _cariCtrl,
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'Cari nama hari libur...',
              border: OutlineInputBorder(),
              contentPadding: EdgeInsets.symmetric(vertical: 8),
            ),
            onChanged: (v) => setState(() => _query = v),
          ),
        ),
        _barisFilter(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '${list.length} hari libur • $namaNegara $_tahun',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ),
        Expanded(
          child: list.isEmpty
              ? const Center(child: Text('Hari libur tidak ditemukan'))
              : ListView.builder(
            itemCount: list.length + 1,
            itemBuilder: (context, i) => i == list.length
                ? _sumberData()
                : _itemLibur(list[i], namaNegara),
          ),
        ),
      ],
    );
  }

  Widget _barisFilter() {
    const pilihan = {
      'semua': 'Semua',
      'mendatang': 'Akan datang',
      'lewat': 'Sudah lewat',
    };

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Wrap(
          spacing: 8,
          children: pilihan.entries.map((e) {
            return ChoiceChip(
              label: Text(e.value),
              selected: _filter == e.key,
              onSelected: (_) => setState(() => _filter = e.key),
            );
          }).toList(),
        ),
      ),
    );
  }

  // ============================================================
  // TAMPILAN DUNIA (beberapa negara dalam satu kalender)
  // ============================================================

  Widget _tampilDunia() {
    return Column(
      children: [
        _barisNegaraDunia(),
        Expanded(
          child: FutureBuilder<HasilDunia>(
            future: _futureDunia,
            builder: (context, snapshot) {
              if (_negaraDunia.isEmpty) {
                return const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'Tambahkan minimal satu negara untuk melihat kalendernya',
                      textAlign: TextAlign.center,
                    ),
                  ),
                );
              }
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(),
                      SizedBox(height: 12),
                      Text('Memuat data negara...'),
                    ],
                  ),
                );
              }
              if (snapshot.hasError || snapshot.data == null) {
                return Center(
                  child: FilledButton.icon(
                    onPressed: _reloadDunia,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Coba lagi'),
                  ),
                );
              }
              return _kalenderDunia(snapshot.data!);
            },
          ),
        ),
      ],
    );
  }

  Widget _barisNegaraDunia() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final k in _negaraDunia)
              InputChip(
                avatar: CircleAvatar(
                  radius: 6,
                  backgroundColor: _warnaNegara(k),
                ),
                label: Text(_negara[k] ?? k),
                onDeleted: () {
                  setState(() {
                    _negaraDunia.remove(k);
                    _terpilih = null;
                    _futureDunia = _muatDunia();
                  });
                },
              ),
            if (_negaraDunia.length < _maksNegaraDunia)
              ActionChip(
                avatar: const Icon(Icons.add, size: 18),
                label: const Text('Tambah negara'),
                onPressed: _pilihNegaraDunia,
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _pilihNegaraDunia() async {
    var cari = '';

    final kode = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialog) {
          final daftar = _negara.entries
              .where((e) =>
          !_negaraDunia.contains(e.key) &&
              e.value.toLowerCase().contains(cari.toLowerCase()))
              .toList();

          return AlertDialog(
            title: const Text('Tambah negara'),
            content: SizedBox(
              width: double.maxFinite,
              height: 360,
              child: Column(
                children: [
                  TextField(
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Cari negara...',
                    ),
                    onChanged: (v) => setDialog(() => cari = v),
                  ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: daftar.length,
                      itemBuilder: (c, i) => ListTile(
                        title: Text(daftar[i].value),
                        onTap: () => Navigator.pop(ctx, daftar[i].key),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Batal'),
              ),
            ],
          );
        },
      ),
    );

    if (kode == null || !mounted) return;
    setState(() {
      _negaraDunia.add(kode);
      _terpilih = null;
      _futureDunia = _muatDunia();
    });
  }

  /// Tanggal bulan ini yang TIDAK libur di semua negara terpilih.
  /// Berguna untuk merencanakan perjalanan atau jadwal lintas negara.
  Widget _kartuHariKerja(
      Map<DateTime, List<LiburNegara>> events, HasilDunia hasil) {
    final cs = Theme.of(context).colorScheme;
    final jumlahHari = DateTime(_fokus.year, _fokus.month + 1, 0).day;
    final now = DateTime.now();
    final hariIni = DateTime(now.year, now.month, now.day);
    final aman = <int>[];

    for (var h = 1; h <= jumlahHari; h++) {
      final d = DateTime(_fokus.year, _fokus.month, h);
      if (d.isBefore(hariIni)) continue;
      final libur = events[DateTime.utc(d.year, d.month, d.day)] ??
          <LiburNegara>[];
      if (libur.isNotEmpty) continue;
      aman.add(h);
    }

    return Card(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      color: cs.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.event_available),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Tanggal bebas libur • ${_namaBulan[_fokus.month - 1]}',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              aman.isEmpty
                  ? 'Tidak ada tanggal yang bebas libur di semua '
                  'negara terpilih bulan ini.'
                  : '${aman.length} tanggal tanpa libur terdata di '
                  '${_negaraDunia.length} negara. Tekan tanggal untuk detail.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (hasil.gagal.isNotEmpty)
              Text(
                'Data ${hasil.gagal.map((k) => _negara[k] ?? k).join(', ')} '
                    'belum termuat, hasil belum lengkap.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            if (aman.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final h in aman)
                    ActionChip(
                      label: Text('$h'),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => setState(() =>
                      _terpilih = DateTime(_fokus.year, _fokus.month, h)),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 6),
            Text(
              'Berdasarkan data Nager.Date. Libur berbasis kalender lunar '
                  'mungkin belum tercakup. Cek sumber resmi sebelum '
                  'merencanakan perjalanan atau jadwal.',
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _kalenderDunia(HasilDunia hasil) {
    // susun semua libur: tanggal -> daftar (negara, libur)
    final events = <DateTime, List<LiburNegara>>{};
    for (final e in hasil.data.entries) {
      for (final l in _saring(e.value)) {
        final d = l.date;
        if (d == null) continue;
        events
            .putIfAbsent(DateTime.utc(d.year, d.month, d.day), () => [])
            .add(LiburNegara(e.key, l));
      }
    }

    final cs = Theme.of(context).colorScheme;
    final total = _negaraDunia.length;

    // ---- isi di bawah kalender ----
    final bawah = <Widget>[];

    if (_terpilih != null) {
      final t = _terpilih!;
      final harian = events[DateTime.utc(t.year, t.month, t.day)] ?? [];
      final jumlahLibur = harian.map((e) => e.kode).toSet().length;

      bawah.add(Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Text(
          '${formatTanggal(t)} • $jumlahLibur dari $total negara libur',
          style: Theme.of(context).textTheme.titleSmall,
        ),
      ));

      for (final k in _negaraDunia) {
        final libur = harian.where((e) => e.kode == k).toList();
        final namaNegara = _negara[k] ?? k;
        final adaLibur = libur.isNotEmpty;

        bawah.add(Card(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: ListTile(
            leading: CircleAvatar(
              radius: 14,
              backgroundColor: _warnaNegara(k),
              child: Icon(
                adaLibur ? Icons.celebration : Icons.work_outline,
                size: 16,
                color: Colors.white,
              ),
            ),
            title: Text(namaNegara),
            subtitle: Text(
              adaLibur
                  ? libur.map((e) => e.libur.namaLokal).join(', ')
                  : 'Tidak ada data libur',
              style: TextStyle(color: adaLibur ? null : Colors.grey),
            ),
            trailing: adaLibur ? const Icon(Icons.chevron_right) : null,
            onTap: adaLibur
                ? () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => DetailPage(
                  libur: libur.first.libur,
                  namaNegara: namaNegara,
                ),
              ),
            )
                : null,
          ),
        ));
      }

      bawah.add(_bagianCatatan(
        tanggal: t,
        pilihanKode: List<String>.of(_negaraDunia),
        kodeAwal: 'ALL',
        liburHari: {
          for (final k in _negaraDunia)
            k: harian.where((e) => e.kode == k).map((e) => e.libur).toList(),
        },
      ));
    } else {
      final bulanIni = <LiburNegara>[];
      for (final list in events.values) {
        for (final e in list) {
          final d = e.libur.date;
          if (d != null && d.year == _fokus.year && d.month == _fokus.month) {
            bulanIni.add(e);
          }
        }
      }
      bulanIni.sort((a, b) => a.libur.tanggal.compareTo(b.libur.tanggal));

      bawah.add(Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Text(
          'Hari libur ${_namaBulan[_fokus.month - 1]} ${_fokus.year}',
          style: Theme.of(context).textTheme.titleSmall,
        ),
      ));

      if (bulanIni.isEmpty) {
        bawah.add(const Padding(
          padding: EdgeInsets.all(16),
          child: Text('Tidak ada hari libur bulan ini'),
        ));
      } else {
        for (final e in bulanIni) {
          final warna = _warnaNegara(e.kode);
          final namaNegara = _negara[e.kode] ?? e.kode;

          bawah.add(Card(
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: ListTile(
              leading: Container(
                width: 48,
                padding: const EdgeInsets.symmetric(vertical: 4),
                decoration: BoxDecoration(
                  color: warna.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: warna),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      e.libur.angkaTanggal,
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 16),
                    ),
                    Text(e.libur.bulanPendek,
                        style: const TextStyle(fontSize: 10)),
                  ],
                ),
              ),
              title: Text(e.libur.namaLokal),
              subtitle: Text('$namaNegara • ${e.libur.nama}'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) =>
                      DetailPage(libur: e.libur, namaNegara: namaNegara),
                ),
              ),
            ),
          ));
        }
      }
    }

    return ListView(
      children: [
        if (hasil.gagal.isNotEmpty)
          Container(
            width: double.infinity,
            color: cs.errorContainer,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Gagal memuat: '
                        '${hasil.gagal.map((k) => _negara[k] ?? k).join(', ')}',
                  ),
                ),
                TextButton(
                  onPressed: _reloadDunia,
                  child: const Text('Coba lagi'),
                ),
              ],
            ),
          ),
        TableCalendar<Object>(
          locale: 'id_ID',
          firstDay: DateTime.utc(_tahun, 1, 1),
          lastDay: DateTime.utc(_tahun, 12, 31),
          focusedDay: _fokus,
          startingDayOfWeek: _awalPekan,
          calendarFormat: CalendarFormat.month,
          availableCalendarFormats: const {CalendarFormat.month: 'Bulan'},
          headerStyle: const HeaderStyle(
            formatButtonVisible: false,
            titleCentered: true,
          ),
          selectedDayPredicate: (d) => isSameDay(_terpilih, d),
          eventLoader: (day) {
            final key = DateTime.utc(day.year, day.month, day.day);
            return <Object>[
              ...(events[key] ?? <LiburNegara>[]),
              ..._catatanUntuk(day, _negaraDunia.toSet()),
            ];
          },
          onDaySelected: (selected, focused) {
            setState(() {
              _terpilih = isSameDay(_terpilih, selected) ? null : selected;
              _fokus = focused;
            });
          },
          onPageChanged: (focused) {
            setState(() {
              _fokus = focused;
              _terpilih = null;
            });
          },
          calendarStyle: CalendarStyle(
            todayDecoration: BoxDecoration(
              color: cs.primary.withValues(alpha: 0.35),
              shape: BoxShape.circle,
            ),
            todayTextStyle: const TextStyle(fontWeight: FontWeight.bold),
            weekendTextStyle: _tandaiAkhirPekan
                ? TextStyle(color: Colors.red.shade300)
                : const TextStyle(),
            selectedDecoration: BoxDecoration(
              color: cs.primary,
              shape: BoxShape.circle,
            ),
          ),
          calendarBuilders: CalendarBuilders<Object>(
            markerBuilder: (context, day, list) {
              if (list.isEmpty) return null;
              final kodeUnik = list
                  .whereType<LiburNegara>()
                  .map((e) => e.kode)
                  .toSet()
                  .toList()
                ..sort((a, b) => _negaraDunia
                    .indexOf(a)
                    .compareTo(_negaraDunia.indexOf(b)));
              final adaCatatan = list.whereType<Catatan>().isNotEmpty;
              Widget titik(Color c) => Container(
                width: 6,
                height: 6,
                margin: const EdgeInsets.symmetric(horizontal: 1),
                decoration: BoxDecoration(shape: BoxShape.circle, color: c),
              );
              return Positioned(
                bottom: 4,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final k in kodeUnik) titik(_warnaNegara(k)),
                    if (adaCatatan) titik(_warnaCatatan),
                  ],
                ),
              );
            },
          ),
        ),
        // legenda warna negara
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Wrap(
            alignment: WrapAlignment.center,
            spacing: 12,
            children: [
              for (final k in _negaraDunia)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _warnaNegara(k),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(_negara[k] ?? k,
                        style: Theme.of(context).textTheme.labelSmall),
                  ],
                ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: _warnaCatatan,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text('Catatan',
                      style: Theme.of(context).textTheme.labelSmall),
                ],
              ),
            ],
          ),
        ),
        _kartuHariKerja(events, hasil),
        const Divider(),
        ...bawah,
        _sumberData(),
      ],
    );
  }

  // ============================================================
  // WIDGET BANTU
  // ============================================================

  Widget _bannerOffline() {
    return Container(
      width: double.infinity,
      color: Theme.of(context).colorScheme.tertiaryContainer,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: const Row(
        children: [
          Icon(Icons.cloud_off, size: 18),
          SizedBox(width: 8),
          Expanded(
            child: Text('Mode offline: menampilkan data yang tersimpan'),
          ),
        ],
      ),
    );
  }

  Widget _kartuBerikutnya(Libur l) {
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      color: Theme.of(context).colorScheme.primaryContainer,
      child: ListTile(
        dense: true,
        leading: const Icon(Icons.event_available),
        title: Text(
          'Libur berikutnya: ${l.namaLokal}',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Text('${l.tanggalLengkap} • ${l.status}'),
      ),
    );
  }

  Widget _sumberData() {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Center(
        child: Text(
          'Sumber data: Nager.Date (date.nager.at)',
          style: Theme.of(context).textTheme.labelSmall,
        ),
      ),
    );
  }

  Widget _itemLibur(Libur l, String namaNegara) {
    final abu = l.sudahLewat;
    final warnaTeks = abu ? Colors.grey : null;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: ListTile(
        leading: Container(
          width: 48,
          padding: const EdgeInsets.symmetric(vertical: 4),
          decoration: BoxDecoration(
            color: abu
                ? Colors.grey.shade300
                : Theme.of(context).colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                l.angkaTanggal,
                style: const TextStyle(
                    fontWeight: FontWeight.bold, fontSize: 16),
              ),
              Text(l.bulanPendek, style: const TextStyle(fontSize: 10)),
            ],
          ),
        ),
        title: Text(l.namaLokal, style: TextStyle(color: warnaTeks)),
        subtitle: Text(
          '${l.nama} • ${l.hari}',
          style: TextStyle(color: warnaTeks),
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => DetailPage(libur: l, namaNegara: namaNegara),
            ),
          );
        },
      ),
    );
  }
}

// ============================================================
// HALAMAN DETAIL  (lib/pages/detail_page.dart)
// ============================================================

class DetailPage extends StatelessWidget {
  final Libur libur;
  final String namaNegara;

  const DetailPage({super.key, required this.libur, required this.namaNegara});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Detail Hari Libur')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Icon(Icons.calendar_month,
              size: 64, color: Theme.of(context).colorScheme.primary),
          const SizedBox(height: 8),
          Text(
            libur.namaLokal,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          Text(
            libur.tanggalLengkap,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const Divider(height: 32),
          _baris('Nama lokal', libur.namaLokal),
          _baris('Nama Inggris', libur.nama),
          _baris('Tanggal', libur.tanggalLengkap),
          _baris('Status', libur.status),
          _baris('Negara', '$namaNegara (${libur.kodeNegara})'),
          _baris('Cakupan', libur.global ? 'Nasional' : 'Regional'),
          _baris('Jenis', libur.jenis.join(', ')),
          _baris('Sumber', 'Nager.Date'),
        ],
      ),
    );
  }

  Widget _baris(String label, String nilai) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(label,
                style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
          Expanded(child: Text(nilai)),
        ],
      ),
    );
  }
}


// ============================================================
// HALAMAN CATATAN  (dibuka dari notifikasi catatan)
// ============================================================

class DetailCatatanPage extends StatelessWidget {
  final Catatan catatan;
  final String namaNegara;

  const DetailCatatanPage(
      {super.key, required this.catatan, required this.namaNegara});

  @override
  Widget build(BuildContext context) {
    final d = catatan.date;

    return Scaffold(
      appBar: AppBar(title: const Text('Catatan')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Icon(Icons.sticky_note_2, size: 64, color: _warnaCatatan),
          const SizedBox(height: 8),
          Text(
            catatan.teks,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const Divider(height: 32),
          _baris('Tanggal', d == null ? catatan.tanggal : formatTanggal(d)),
          _baris('Negara', namaNegara),
          _baris('Pengingat',
              catatan.adaPengingat ? 'Pukul ${catatan.labelJam}' : 'Tidak ada'),
        ],
      ),
    );
  }

  Widget _baris(String label, String nilai) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(label,
                style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
          Expanded(child: Text(nilai)),
        ],
      ),
    );
  }
}