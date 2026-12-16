import 'package:flutter/material.dart';
import '../models/libur.dart';
import '../models/catatan.dart';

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
          const Icon(Icons.sticky_note_2, size: 64, color: warnaCatatan),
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
