import 'package:flutter/material.dart';

class FakeGpsDialog extends StatelessWidget {
  const FakeGpsDialog({super.key});

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(15.0),
      ),
      title: Row(
        children: [
          Icon(
            Icons.warning_amber_rounded,
            color: Colors.orange.shade800,
          ),
          const SizedBox(width: 10),
          const Text(
            'Peringatan',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
        ],
      ),
      content: const Text(
        'Sistem mendeteksi penggunaan lokasi palsu. Matikan aplikasi lokasi palsu sebelum melanjutkan.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Tutup'),
        ),
      ],
    );
  }
}