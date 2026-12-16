import 'package:flutter/material.dart';

/// Warna penanda catatan di kalender (oranye, beda dari warna negara).
const Color warnaCatatan = Color(0xFFFB8C00);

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

