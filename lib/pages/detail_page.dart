import 'package:flutter/material.dart';
import '../models/libur.dart';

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
