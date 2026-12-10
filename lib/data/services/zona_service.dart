import 'dart:convert';

import 'package:http/http.dart' as http;

import 'package:jaga_tani/data/services/ml_service.dart';

/// Hanya Zona A yang ditampilkan di aplikasi. Zona B dan C tetap ada di backend.
const String kZonaAktif = 'zone_a';

const Duration _timeoutZona = Duration(seconds: 6);

class LahanInfo {
  final String zonaId;
  final String nama;
  final String tanaman;
  final double ambangSiram;

  const LahanInfo({
    required this.zonaId,
    required this.nama,
    required this.tanaman,
    required this.ambangSiram,
  });

  factory LahanInfo.fromJson(Map<String, dynamic> json) => LahanInfo(
        zonaId: json['zona_id'] as String,
        nama: json['nama'] as String? ?? json['zona_id'] as String,
        tanaman: json['tanaman'] as String? ?? '-',
        ambangSiram: (json['ambang_siram'] as num?)?.toDouble() ?? 0,
      );
}

class SensorTerbaru {
  final bool tersedia;
  final String? pesan;
  final double? kelembabanTanah;
  final double? suhuUdara;
  final double? kelembabanUdara;
  final String? timestamp;
  final double? umurMenit;

  const SensorTerbaru({
    required this.tersedia,
    this.pesan,
    this.kelembabanTanah,
    this.suhuUdara,
    this.kelembabanUdara,
    this.timestamp,
    this.umurMenit,
  });

  factory SensorTerbaru.fromJson(Map<String, dynamic> json) => SensorTerbaru(
        tersedia: json['tersedia'] as bool? ?? false,
        pesan: json['pesan'] as String?,
        kelembabanTanah: (json['kelembaban_tanah'] as num?)?.toDouble(),
        suhuUdara: (json['suhu_udara'] as num?)?.toDouble(),
        kelembabanUdara: (json['kelembaban_udara'] as num?)?.toDouble(),
        timestamp: json['timestamp'] as String?,
        umurMenit: (json['umur_menit'] as num?)?.toDouble(),
      );
}

class AksiLaporan {
  final String id;
  final String waktu;
  final String jenis;
  final String status;
  final int? durasiMenit;
  final String? jenisPupuk;
  final String? dosis;
  final String sumber;

  const AksiLaporan({
    required this.id,
    required this.waktu,
    required this.jenis,
    required this.status,
    this.durasiMenit,
    this.jenisPupuk,
    this.dosis,
    required this.sumber,
  });

  bool get adalahPupuk => jenis == 'pupuk';

  factory AksiLaporan.fromJson(Map<String, dynamic> json) => AksiLaporan(
        id: json['id']?.toString() ?? '',
        waktu: json['waktu'] as String? ?? '',
        jenis: json['jenis'] as String? ?? '',
        status: json['status'] as String? ?? '',
        durasiMenit: (json['durasi_menit'] as num?)?.toInt(),
        jenisPupuk: json['jenis_pupuk'] as String?,
        dosis: json['dosis'] as String?,
        sumber: json['sumber'] as String? ?? '',
      );
}

class RingkasanLaporan {
  final int hari;
  final int jumlahPenyiraman;
  final int totalDurasiMenit;
  final int jumlahPemupukan;
  final String catatan;
  final List<AksiLaporan> riwayat;

  const RingkasanLaporan({
    required this.hari,
    required this.jumlahPenyiraman,
    required this.totalDurasiMenit,
    required this.jumlahPemupukan,
    required this.catatan,
    required this.riwayat,
  });

  factory RingkasanLaporan.fromJson(Map<String, dynamic> json) => RingkasanLaporan(
        hari: (json['hari'] as num?)?.toInt() ?? 30,
        jumlahPenyiraman: (json['jumlah_penyiraman'] as num?)?.toInt() ?? 0,
        totalDurasiMenit: (json['total_durasi_menit'] as num?)?.toInt() ?? 0,
        jumlahPemupukan: (json['jumlah_pemupukan'] as num?)?.toInt() ?? 0,
        catatan: json['catatan'] as String? ?? '',
        riwayat: (json['riwayat'] as List? ?? [])
            .map((e) => AksiLaporan.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

/// Semua data zona berasal dari backend. Setiap fungsi mengembalikan null jika server tidak bisa
/// dihubungi, supaya layar bisa menampilkan label "offline" dan bukan angka lama.
class ZonaService {
  static Future<Map<String, dynamic>?> _get(String path) async {
    try {
      final res = await http
          .get(Uri.parse('${MlService.baseUrl}$path'))
          .timeout(_timeoutZona);
      if (res.statusCode != 200) return null;
      return jsonDecode(res.body) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  /// Info Zona A dari /lahan (nama, tanaman, ambang siram).
  static Future<LahanInfo?> fetchZonaAktif() async {
    final data = await _get('/lahan');
    if (data == null) return null;
    final daftar = data['lahan'] as List? ?? [];
    for (final e in daftar) {
      final m = e as Map<String, dynamic>;
      if (m['zona_id'] == kZonaAktif) return LahanInfo.fromJson(m);
    }
    return null;
  }

  static Future<SensorTerbaru?> fetchSensorTerbaru() async {
    final data = await _get('/sensor/terbaru?zona=$kZonaAktif');
    return data == null ? null : SensorTerbaru.fromJson(data);
  }

  static Future<RingkasanLaporan?> fetchRingkasan({int hari = 30}) async {
    final data = await _get('/laporan/ringkasan?zona=$kZonaAktif&hari=$hari');
    return data == null ? null : RingkasanLaporan.fromJson(data);
  }
}
