import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/libur.dart';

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
