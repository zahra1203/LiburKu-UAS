import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/catatan.dart';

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
