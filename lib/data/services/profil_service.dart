import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

const String _kunciProfil = 'profil_pengguna_v1';

/// Profil disimpan di perangkat. Nilai awal kosong, bukan data contoh.
class ProfilPengguna {
  final String nama;
  final String tanaman;
  final double luasHa;
  final String zonaId;

  const ProfilPengguna({
    this.nama = '',
    this.tanaman = '',
    this.luasHa = 0,
    this.zonaId = 'zone_a',
  });

  bool get sudahDiisi => nama.trim().isNotEmpty;

  ProfilPengguna copyWith({String? nama, String? tanaman, double? luasHa}) => ProfilPengguna(
        nama: nama ?? this.nama,
        tanaman: tanaman ?? this.tanaman,
        luasHa: luasHa ?? this.luasHa,
        zonaId: zonaId,
      );

  Map<String, dynamic> toJson() => {
        'nama': nama,
        'tanaman': tanaman,
        'luas_ha': luasHa,
        'zona_id': zonaId,
      };

  factory ProfilPengguna.fromJson(Map<String, dynamic> json) => ProfilPengguna(
        nama: json['nama'] as String? ?? '',
        tanaman: json['tanaman'] as String? ?? '',
        luasHa: (json['luas_ha'] as num?)?.toDouble() ?? 0,
        zonaId: json['zona_id'] as String? ?? 'zone_a',
      );
}

class ProfilService {
  static Future<ProfilPengguna> muat() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kunciProfil);
      if (raw == null) return const ProfilPengguna();
      return ProfilPengguna.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return const ProfilPengguna();
    }
  }

  static Future<void> simpan(ProfilPengguna profil) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kunciProfil, jsonEncode(profil.toJson()));
    } catch (_) {
      // Penyimpanan lokal gagal: profil tetap tampil selama aplikasi berjalan.
    }
  }
}
