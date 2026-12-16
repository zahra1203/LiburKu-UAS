import 'package:flutter/material.dart';

import '../models/catatan.dart';
import '../models/libur.dart';
import '../services/catatan_service.dart';
import 'detail_catatan_page.dart';

/// Halaman daftar semua catatan yang tersimpan di perangkat.
class CatatanPage extends StatefulWidget {
  final Map<String, String> negara;

  const CatatanPage({super.key, required this.negara});

  @override
  State<CatatanPage> createState() => _CatatanPageState();
}

class _CatatanPageState extends State<CatatanPage> {
  late final Future<List<Catatan>> _future = _muat();

  Future<List<Catatan>> _muat() async {
    final daftar = await CatatanService.muat();
    daftar.sort((a, b) => a.tanggal.compareTo(b.tanggal));
    return daftar;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Catatan Saya')),
      body: FutureBuilder<List<Catatan>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return const Center(child: Text('Gagal memuat catatan'));
          }
          final daftar = snapshot.data ?? [];
          if (daftar.isEmpty) {
            return const Center(child: Text('Belum ada catatan'));
          }
          return ListView.builder(
            itemCount: daftar.length,
            itemBuilder: (context, i) {
              final c = daftar[i];
              final d = c.date;
              final nama = c.kode == 'ALL'
                  ? 'Semua negara'
                  : (widget.negara[c.kode] ?? c.kode);
              return Card(
                margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: ListTile(
                  leading: const Icon(Icons.sticky_note_2, color: warnaCatatan),
                  title: Text(c.teks),
                  subtitle: Text(
                    '${d == null ? c.tanggal : formatTanggal(d)} • $nama',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          DetailCatatanPage(catatan: c, namaNegara: nama),
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
