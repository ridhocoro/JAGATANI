import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jaga_tani/data/services/ml_service.dart';

const String _kunciRiwayat = 'chatbot_riwayat_v1';
const int _maksPesanDikirim = 10;
const int _maksPesanDisimpan = 50;
const int _sisiMaksGambar = 1024;

class PesanChatbot {
  final String role; // 'user' atau 'assistant'
  final String content;
  final bool punyaGambar;

  const PesanChatbot({
    required this.role,
    required this.content,
    this.punyaGambar = false,
  });

  Map<String, dynamic> toJson() => {
        'role': role,
        'content': content,
        'punya_gambar': punyaGambar,
      };

  factory PesanChatbot.fromJson(Map<String, dynamic> json) => PesanChatbot(
        role: json['role'] as String,
        content: json['content'] as String,
        punyaGambar: json['punya_gambar'] as bool? ?? false,
      );
}

class HasilChatbot {
  final String balasan;
  final bool gambarDiabaikan;

  const HasilChatbot({required this.balasan, required this.gambarDiabaikan});
}

class ChatbotException implements Exception {
  final String pesan;
  ChatbotException(this.pesan);

  @override
  String toString() => pesan;
}

class ChatbotService {
  static const Duration _timeout = Duration(seconds: 40);

  /// Mengirim riwayat chat ke backend. Gambar (base64) hanya dikirim untuk pesan terakhir.
  static Future<HasilChatbot> kirim({
    required List<PesanChatbot> riwayat,
    List<String> gambarBase64 = const [],
  }) async {
    final terakhir = riwayat.length > _maksPesanDikirim
        ? riwayat.sublist(riwayat.length - _maksPesanDikirim)
        : riwayat;

    final pesanJson = <Map<String, dynamic>>[];
    for (var i = 0; i < terakhir.length; i++) {
      final p = terakhir[i];
      final adalahTerakhir = i == terakhir.length - 1;
      pesanJson.add({
        'role': p.role,
        'content': p.content,
        if (adalahTerakhir && gambarBase64.isNotEmpty) 'gambar_base64': gambarBase64,
      });
    }

    final url = Uri.parse('${MlService.baseUrl}/chatbot/chat');
    http.Response response;
    try {
      response = await http
          .post(
            url,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'pesan': pesanJson}),
          )
          .timeout(_timeout);
    } catch (_) {
      throw ChatbotException(
          'Tidak bisa terhubung ke server. Periksa koneksi internet atau alamat server.');
    }

    if (response.statusCode != 200) {
      throw ChatbotException(_pesanError(response.statusCode));
    }

    try {
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      return HasilChatbot(
        balasan: data['balasan'] as String,
        gambarDiabaikan: data['gambar_diabaikan'] as bool? ?? false,
      );
    } catch (_) {
      throw ChatbotException('Jawaban dari server tidak bisa dibaca.');
    }
  }

  static String _pesanError(int kode) {
    if (kode == 422) return 'Foto terlalu banyak atau format tidak sesuai.';
    if (kode == 503) return 'Chatbot belum diaktifkan di server.';
    return 'Layanan AI sedang bermasalah (kode $kode). Coba lagi sebentar.';
  }

  /// Memperkecil foto dan mengubahnya menjadi base64 JPEG. Dijalankan di isolate agar UI tidak macet.
  static Future<String> kompresKeBase64(Uint8List bytes) => compute(_prosesGambar, bytes);

  static Future<List<PesanChatbot>> muatRiwayat() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kunciRiwayat);
      if (raw == null) return [];
      final list = jsonDecode(raw) as List;
      return list
          .map((e) => PesanChatbot.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> simpanRiwayat(List<PesanChatbot> riwayat) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final potong = riwayat.length > _maksPesanDisimpan
          ? riwayat.sublist(riwayat.length - _maksPesanDisimpan)
          : riwayat;
      await prefs.setString(
        _kunciRiwayat,
        jsonEncode(potong.map((p) => p.toJson()).toList()),
      );
    } catch (_) {
      // Penyimpanan lokal bersifat opsional, jadi kegagalan tidak perlu menghentikan aplikasi.
    }
  }

  static Future<void> hapusRiwayat() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kunciRiwayat);
    } catch (_) {}
  }
}

String _prosesGambar(Uint8List bytes) {
  final asli = img.decodeImage(bytes);
  if (asli == null) {
    throw Exception('Foto tidak bisa dibaca.');
  }
  img.Image hasil = asli;
  if (asli.width > _sisiMaksGambar || asli.height > _sisiMaksGambar) {
    final lebarDulu = asli.width >= asli.height;
    hasil = img.copyResize(
      asli,
      width: lebarDulu ? _sisiMaksGambar : null,
      height: lebarDulu ? null : _sisiMaksGambar,
    );
  }
  return base64Encode(img.encodeJpg(hasil, quality: 80));
}