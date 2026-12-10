import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Avatar berupa huruf pertama nama. Warna dipilih dari nama, jadi tetap sama untuk nama yang sama.
class AvatarInisial extends StatelessWidget {
  final String nama;
  final double radius;

  const AvatarInisial({super.key, required this.nama, this.radius = 32});

  static const List<Color> _palet = [
    Color(0xFF2E7D32),
    Color(0xFF8D6E63),
    Color(0xFF1565C0),
    Color(0xFFEF6C00),
    Color(0xFF6A1B9A),
  ];

  String get _huruf {
    final bersih = nama.trim();
    if (bersih.isEmpty) return '?';
    return String.fromCharCode(bersih.runes.first).toUpperCase();
  }

  Color get _warna {
    final bersih = nama.trim();
    if (bersih.isEmpty) return _palet.first;
    final hash = bersih.runes.fold<int>(0, (a, r) => (a * 31 + r) & 0x7fffffff);
    return _palet[hash % _palet.length];
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: radius * 2,
      height: radius * 2,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: _warna,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.black, width: 2),
        boxShadow: const [
          BoxShadow(color: Colors.black, offset: Offset(3, 3), blurRadius: 0),
        ],
      ),
      child: Text(
        _huruf,
        style: GoogleFonts.spaceGrotesk(
          color: Colors.white,
          fontWeight: FontWeight.w900,
          fontSize: radius * 0.9,
        ),
      ),
    );
  }
}
