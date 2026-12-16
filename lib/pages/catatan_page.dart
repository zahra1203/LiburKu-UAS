import 'package:flutter/material.dart';
import '../main.dart';

class CatatanPage extends StatelessWidget {
  final Map<String, String> negara;
  const CatatanPage({super.key, required this.negara});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Catatan Saya')),
      body: FutureBuilder<List<Catatan>>(
        future: CatatanService.muat(),
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return const Center(child: Text('Gagal memuat catatan'));
          }
          final daftar = snapshot.data ?? [];
          daftar.sort((a, b) => a.tanggal.compareTo(b.tanggal));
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
                  : (negara[c.kode] ?? c.kode);
              return Card(
                child: ListTile(
                  leading: const Icon(Icons.sticky_note_2, color: Colors.orange),
                  title: Text(c.teks),
                  subtitle: Text(
                      '${d == null ? c.tanggal : formatTanggal(d)} • $nama'),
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