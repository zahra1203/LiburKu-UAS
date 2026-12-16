import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import '../models/libur.dart';
import '../models/catatan.dart';
import '../pages/detail_page.dart';
import '../pages/detail_catatan_page.dart';

/// Kunci navigator supaya notifikasi bisa membuka halaman detail.
final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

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
