
const namaHari = [
  'Senin', 'Selasa', 'Rabu', 'Kamis', 'Jumat', 'Sabtu', 'Minggu',
];
const namaBulan = [
  'Januari', 'Februari', 'Maret', 'April', 'Mei', 'Juni',
  'Juli', 'Agustus', 'September', 'Oktober', 'November', 'Desember',
];
const daftarBulanPendek = [
  'JAN', 'FEB', 'MAR', 'APR', 'MEI', 'JUN',
  'JUL', 'AGU', 'SEP', 'OKT', 'NOV', 'DES',
];

String formatTanggal(DateTime d) =>
    '${namaHari[d.weekday - 1]}, ${d.day} ${namaBulan[d.month - 1]} ${d.year}';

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
    return d == null ? '-' : namaHari[d.weekday - 1];
  }

  String get angkaTanggal {
    final d = date;
    return d == null ? '-' : d.day.toString();
  }

  String get bulanPendek {
    final d = date;
    return d == null ? '' : daftarBulanPendek[d.month - 1];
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
