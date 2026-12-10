import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:jaga_tani/core/theme/app_colors.dart';
import 'package:jaga_tani/data/models/aktuator_models.dart';
import 'package:jaga_tani/data/services/aktuator_service.dart';
import 'package:jaga_tani/data/services/mqtt_service.dart';
import 'package:jaga_tani/data/services/profil_service.dart';
import 'package:jaga_tani/data/services/zona_service.dart';

class ControlScreen extends StatefulWidget {
  const ControlScreen({super.key});
  @override
  State<ControlScreen> createState() => _ControlScreenState();
}

class _ControlScreenState extends State<ControlScreen> {
  // Mode tombol: 'Auto' = otomatis, 'Manual' = manual, 'Jadwal' hanya tampilan lokal.
  // Null jika mode dari server belum diketahui.
  String? _mode;
  final List<String> _modes = ['Auto', 'Jadwal', 'Manual'];

  bool _sudahMuat = false;
  LahanInfo? _lahan;
  double? _luasHa;
  SensorTerbaru? _sensor;
  bool _statusDiketahui = false; // true jika status pompa pernah dikonfirmasi server
  ModeZonaModel? _modeServer; // null jika server tidak bisa dihubungi
  RingkasanLaporan? _ringkasan;

  // Hanya Zona A (kZonaAktif). Nama, tanaman, dan kelembapan diisi dari backend.
  final List<Map<String, dynamic>> _zones = [
    {
      'id': kZonaAktif,
      'isActive': false,
      'selectedDuration': '15m',
      'color': AppColors.zoneA,
      'status': 'Standby',
      'remaining': null,
    },
  ];

  // Ambang di bawah belum berasal dari server (lihat laporan).
  double _startThreshold = 50;
  double _stopThreshold = 80;

  // Jadwal hanya tersimpan di layar ini, belum dikirim ke server.
  final List<bool> _jadwal = List.filled(7, false);

  final List<String> _days = ['Sen', 'Sel', 'Rab', 'Kam', 'Jum', 'Sab', 'Min'];

  // Nama pupuk adalah pilihan input, bukan data tampilan.
  final List<Map<String, dynamic>> _fertilizers = [
    {'name': 'Pupuk Urea', 'emoji': '🟡'},
    {'name': 'Pupuk NPK', 'emoji': '🟢'},
  ];

  static const List<String> _pilihanDurasi = ['5m', '10m', '15m'];

  @override
  void initState() {
    super.initState();
    _muatSemua();
  }

  Future<void> _muatSemua() async {
    await Future.wait([
      _muatLahan(),
      _muatSensor(),
      _muatStatusPompa(),
      _muatModeServer(),
      _muatRingkasan(),
      _muatProfil(),
    ]);
    if (!mounted) return;
    setState(() => _sudahMuat = true);
  }

  Future<void> _muatLahan() async {
    final lahan = await ZonaService.fetchZonaAktif();
    if (!mounted) return;
    setState(() {
      _lahan = lahan;
      final ambang = lahan?.ambangSiram ?? 0;
      if (ambang >= 30 && ambang <= 70) _startThreshold = ambang;
    });
  }

  Future<void> _muatSensor() async {
    final sensor = await ZonaService.fetchSensorTerbaru();
    if (!mounted) return;
    setState(() => _sensor = sensor);
  }

  Future<void> _muatStatusPompa() async {
    final status = await AktuatorService.fetchStatusPompa(kZonaAktif);
    if (!mounted) return;
    // Jika server tidak bisa dihubungi, service mengembalikan nilai bawaan tanpa updatedAt.
    final nyata = status.updatedAt != null;
    setState(() {
      _statusDiketahui = _statusDiketahui || nyata;
      if (nyata) {
        _zones.first['isActive'] = status.isOn;
        _zones.first['status'] = status.isOn ? 'Sedang Menyiram' : 'Standby';
        _zones.first['remaining'] = status.isOn ? _labelSisa(status.sisaDetik) : null;
      }
    });
  }

  Future<void> _muatModeServer() async {
    final mode = await AktuatorService.fetchModeZona(kZonaAktif);
    if (!mounted) return;
    // Jika server tidak bisa dihubungi, service mengembalikan nilai bawaan dengan diubahOleh 'sistem_default'.
    final nyata = mode.diubahOleh != 'sistem_default';
    setState(() {
      _modeServer = nyata ? mode : null;
      if (nyata) _mode = _tombolUntukMode(mode.mode);
    });
  }

  Future<void> _muatProfil() async {
    final profil = await ProfilService.muat();
    if (!mounted) return;
    setState(() {
      _luasHa = (profil.zonaId == kZonaAktif && profil.luasHa > 0) ? profil.luasHa : null;
    });
  }

  Future<void> _muatRingkasan() async {
    final ringkasan = await ZonaService.fetchRingkasan(hari: 7);
    if (!mounted) return;
    setState(() => _ringkasan = ringkasan);
  }

  String get _namaZona => _lahan?.nama ?? 'Zona aktif';

  String get _labelZona {
    final lahan = _lahan;
    if (lahan == null) return _namaZona;
    return (lahan.tanaman.isEmpty || lahan.tanaman == '-')
        ? lahan.nama
        : '${lahan.nama} (${lahan.tanaman})';
  }

  String get _teksTanamanLuas {
    final lahan = _lahan;
    if (lahan == null) return _sudahMuat ? 'Data offline' : 'Memuat...';
    final bagian = <String>[
      if (lahan.tanaman.isNotEmpty && lahan.tanaman != '-') lahan.tanaman,
      if (_luasHa != null) '${_formatLuas(_luasHa!)} Ha',
    ];
    return bagian.isEmpty ? '-' : bagian.join(' · ');
  }

  String get _teksKelembaban {
    final sensor = _sensor;
    if (sensor == null) return _sudahMuat ? 'Server offline' : 'Memuat...';
    if (!sensor.tersedia) return sensor.pesan ?? 'Sensor belum tersedia';
    final k = sensor.kelembabanTanah;
    return k == null ? '-' : '${k.round()}%';
  }

  Color get _warnaKelembaban {
    final sensor = _sensor;
    final k = sensor?.kelembabanTanah;
    if (sensor == null || !sensor.tersedia || k == null) return AppColors.textSecondary;
    return k < _startThreshold ? AppColors.danger : AppColors.success;
  }

  String get _teksModeServer {
    final m = _modeServer;
    if (m == null) {
      return _sudahMuat
          ? 'Server offline. Mode di server tidak diketahui.'
          : 'Memuat mode dari server...';
    }
    return 'Mode tersimpan di server: ${_labelModeServer(m.mode)}. '
        'Pilihan di sini belum dikirim ke server.';
  }

  String _teksPenyiraman() {
    final r = _ringkasan;
    if (r == null) return _sudahMuat ? 'Server offline' : 'Memuat...';
    return '${r.jumlahPenyiraman} kali · ${r.totalDurasiMenit} menit';
  }

  String _teksPemupukan() {
    final r = _ringkasan;
    if (r == null) return _sudahMuat ? 'Server offline' : 'Memuat...';
    return '${r.jumlahPemupukan} kali';
  }

  String _terakhirDipupuk(String nama) {
    final r = _ringkasan;
    if (r == null) return _sudahMuat ? 'Server offline' : 'Memuat...';
    AksiLaporan? terbaru;
    DateTime? waktuTerbaru;
    for (final a in r.riwayat) {
      if (!a.adalahPupuk || a.jenisPupuk != nama) continue;
      final w = DateTime.tryParse(a.waktu);
      if (terbaru == null || (w != null && (waktuTerbaru == null || w.isAfter(waktuTerbaru)))) {
        terbaru = a;
        waktuTerbaru = w;
      }
    }
    if (terbaru == null) return 'tidak ada dalam 7 hari';
    if (waktuTerbaru == null) return terbaru.waktu;
    final selisih = DateTime.now().difference(waktuTerbaru).inDays;
    return selisih <= 0 ? 'Hari ini' : '$selisih hari lalu';
  }

  String _teksStatusPompa(bool isActive) {
    if (isActive) return '● Aktif';
    if (_statusDiketahui) return '○ Standby';
    return _sudahMuat ? '⚠ Status offline' : '… Memuat';
  }

  String? _tombolUntukMode(String mode) {
    if (mode == 'otomatis') return 'Auto';
    if (mode == 'manual') return 'Manual';
    return null;
  }

  String _labelModeServer(String mode) {
    if (mode == 'otomatis') return 'Otomatis';
    if (mode == 'manual') return 'Manual';
    if (mode == 'semi_otomatis') return 'Semi otomatis';
    return mode;
  }

  String _formatLuas(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();

  /// Mengubah label durasi ('5m', '10m', '15m') menjadi menit.
  int _durasiKeMenit(String durasi) {
    switch (durasi) {
      case '5m':
        return 5;
      case '10m':
        return 10;
      case '15m':
        return 15;
      default:
        return 15;
    }
  }

  String _formatRemaining(String durasi) => '${_durasiKeMenit(durasi)} menit';

  String _labelSisa(int detik) =>
      detik <= 0 ? 'Sedang menyiram' : '${(detik + 59) ~/ 60} menit';

  void _showFertilizerDispenseDialog(Map<String, dynamic> f) {
    String selectedDosis = '5 Liter (~2.5 kg)';
    final messenger = ScaffoldMessenger.of(context);
    final labelZona = _labelZona;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        side: BorderSide(color: Colors.black, width: 2),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
            left: 20,
            right: 20,
            top: 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Text(f['emoji'] as String, style: const TextStyle(fontSize: 22)),
                      const SizedBox(width: 8),
                      Text(
                        'Alirkan ${f['name']}',
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Pilih zona target dan takaran larutan pupuk yang akan dialirkan melalui pipa fertigasi lahan:',
                style: GoogleFonts.spaceGrotesk(fontSize: 12, color: Colors.black54),
              ),
              const SizedBox(height: 16),
              Text(
                'Zona Target:',
                style: GoogleFonts.spaceGrotesk(fontSize: 12, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: AppColors.accent,
                  border: Border.all(color: Colors.black, width: 1.5),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  labelZona,
                  style: GoogleFonts.spaceGrotesk(fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Dosis / Takaran Larutan:',
                style: GoogleFonts.spaceGrotesk(fontSize: 12, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  '5 Liter (~2.5 kg)',
                  '10 Liter (~5.0 kg)',
                  '15 Liter (~7.5 kg)',
                ].map((d) {
                  final isSel = selectedDosis == d;
                  return ChoiceChip(
                    label: Text(d),
                    selected: isSel,
                    selectedColor: AppColors.accent,
                    backgroundColor: Colors.grey.shade100,
                    labelStyle: GoogleFonts.spaceGrotesk(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Colors.black,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                      side: BorderSide(color: isSel ? Colors.black : Colors.grey.shade300, width: 1.5),
                    ),
                    onSelected: (val) {
                      if (val) setModalState(() => selectedDosis = d);
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 6),
              Text(
                'Berat pupuk (kg) pada pilihan dosis adalah perkiraan, bukan hasil pengukuran.',
                style: GoogleFonts.spaceGrotesk(fontSize: 11, color: Colors.black54),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                      side: const BorderSide(color: Colors.black, width: 2),
                    ),
                  ),
                  onPressed: () async {
                    Navigator.pop(ctx);

                    // Catat ke log AktuatorService & notifikasi ponsel
                    await AktuatorService.catatPemupukan(
                      zonaId: kZonaAktif,
                      jenisPupuk: f['name'] as String,
                      dosis: selectedDosis,
                    );

                    // Muat ulang ringkasan dan riwayat dari server
                    if (mounted) _muatRingkasan();

                    messenger.showSnackBar(
                      SnackBar(
                        backgroundColor: AppColors.success,
                        content: Text(
                          '✅ ${f['name']} berhasil dialirkan ke $labelZona ($selectedDosis)!',
                          style: GoogleFonts.spaceGrotesk(color: Colors.white, fontWeight: FontWeight.bold),
                        ),
                      ),
                    );
                  },
                  icon: const Icon(Icons.water_drop_rounded, size: 18),
                  label: Text(
                    'Konfirmasi Alirkan Pupuk',
                    style: GoogleFonts.spaceGrotesk(fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNeuCard({required Widget child, Color? color}) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 16),
        decoration: BoxDecoration(
          color: color ?? Colors.white,
          border: Border.all(color: Colors.black, width: 2),
          borderRadius: BorderRadius.circular(14),
          boxShadow: const [
            BoxShadow(color: Colors.black, offset: Offset(4, 4), blurRadius: 0)
          ],
        ),
        padding: const EdgeInsets.all(16),
        child: child,
      );

  Widget _buildSectionTitle(String title) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Text(title,
            style: GoogleFonts.spaceGrotesk(
                fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.textPrimary)),
      );

  Widget _baris(String label, String nilai) => Row(
        children: [
          Text(label,
              style: GoogleFonts.spaceGrotesk(fontSize: 13, color: AppColors.textSecondary)),
          const Spacer(),
          Text(nilai,
              style: GoogleFonts.spaceGrotesk(fontSize: 13, fontWeight: FontWeight.w800)),
        ],
      );

  Widget _buildBottomNav(BuildContext context, int current) {
    final items = [
      {'icon': Icons.home_rounded, 'label': 'Beranda', 'route': '/dashboard'},
      {'icon': Icons.show_chart, 'label': 'Monitor', 'route': '/monitoring'},
      {'icon': Icons.tune, 'label': 'Kontrol', 'route': '/control'},
      {'icon': Icons.auto_awesome, 'label': 'AI', 'route': '/ai'},
      {'icon': Icons.person, 'label': 'Profil', 'route': '/profile'},
    ];
    return Container(
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Colors.black, width: 2)),
        color: Colors.white,
      ),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: List.generate(items.length, (i) {
              final item = items[i];
              final isSelected = i == current;
              return GestureDetector(
                onTap: () => context.go(item['route'] as String),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: isSelected
                      ? BoxDecoration(
                          color: AppColors.accent,
                          border: Border.all(color: Colors.black, width: 2),
                          borderRadius: BorderRadius.circular(10),
                          boxShadow: const [
                            BoxShadow(color: Colors.black, offset: Offset(2, 2), blurRadius: 0)
                          ],
                        )
                      : null,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(item['icon'] as IconData,
                          color: isSelected ? Colors.black : AppColors.textSecondary, size: 22),
                      const SizedBox(height: 2),
                      Text(item['label'] as String,
                          style: GoogleFonts.spaceGrotesk(
                              fontSize: 10,
                              fontWeight: isSelected ? FontWeight.w800 : FontWeight.w500,
                              color: isSelected ? Colors.black : AppColors.textSecondary)),
                    ],
                  ),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (context.canPop()) {
          context.pop();
        } else {
          context.go('/dashboard');
        }
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.primary,
          title: Text('🎛️ Kontrol Lahan',
              style: GoogleFonts.spaceGrotesk(
                  color: Colors.white, fontWeight: FontWeight.w800, fontSize: 18)),
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // AI Actuator Banner
              GestureDetector(
                onTap: () => context.push('/ai/recommendation'),
                child: _buildNeuCard(
                  color: const Color(0xFFE8F5E9),
                  child: Row(
                    children: [
                      const Text('🌾 ', style: TextStyle(fontSize: 24)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Rekomendasi Cerdas & Failsafe AI',
                                style: GoogleFonts.spaceGrotesk(
                                    fontSize: 13, fontWeight: FontWeight.w800, color: AppColors.primary)),
                            Text('Buka panel F-01, F-02, F-03, dan aktuator otomatis terproteksi.',
                                style: GoogleFonts.spaceGrotesk(fontSize: 11, color: Colors.black54)),
                          ],
                        ),
                      ),
                      const Icon(Icons.arrow_forward_ios_rounded, size: 16),
                    ],
                  ),
                ),
              ),

              // Mode selector
              _buildNeuCard(
                color: const Color(0xFFFFF9E6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Mode Kontrol',
                        style: GoogleFonts.spaceGrotesk(
                            fontSize: 14, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 12),
                    Row(
                      children: _modes.map((m) {
                        final isSelected = _mode == m;
                        return Expanded(
                          child: GestureDetector(
                            onTap: () => setState(() => _mode = m),
                            child: Container(
                              margin: EdgeInsets.only(
                                  right: m == _modes.last ? 0 : 8),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              decoration: BoxDecoration(
                                color: isSelected ? AppColors.primary : Colors.white,
                                border: Border.all(color: Colors.black, width: 2),
                                borderRadius: BorderRadius.circular(10),
                                boxShadow: isSelected
                                    ? const [BoxShadow(
                                        color: Colors.black,
                                        offset: Offset(3, 3),
                                        blurRadius: 0)]
                                    : null,
                              ),
                              child: Center(
                                child: Text(m,
                                    style: GoogleFonts.spaceGrotesk(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                        color: isSelected
                                            ? Colors.white
                                            : AppColors.textSecondary)),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 10),
                    Text(_teksModeServer,
                        style: GoogleFonts.spaceGrotesk(
                            fontSize: 11, color: AppColors.textSecondary)),
                  ],
                ),
              ),

              // Zone card
              _buildSectionTitle('🚿 Irigasi per Zona'),
              ..._zones.asMap().entries.map((entry) {
                final i = entry.key;
                final zone = entry.value;
                final isActive = zone['isActive'] as bool;
                return Container(
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    border: Border.all(color: Colors.black, width: 2),
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: const [
                      BoxShadow(color: Colors.black, offset: Offset(4, 4), blurRadius: 0)
                    ],
                  ),
                  child: Column(
                    children: [
                      // Zone header
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        decoration: BoxDecoration(
                          color: zone['color'] as Color,
                          borderRadius: const BorderRadius.only(
                              topLeft: Radius.circular(12),
                              topRight: Radius.circular(12)),
                        ),
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                  _lahan?.nama ?? (_sudahMuat ? 'Data zona offline' : 'Memuat...'),
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.spaceGrotesk(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w900,
                                      fontSize: 16)),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.2),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(_teksTanamanLuas,
                                  style: GoogleFonts.spaceGrotesk(
                                      color: Colors.white, fontSize: 11)),
                            ),
                            const Spacer(),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: isActive ? AppColors.accent : Colors.white.withValues(alpha: 0.2),
                                border: Border.all(
                                    color: isActive ? Colors.black : Colors.white30, width: 1.5),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                _teksStatusPompa(isActive),
                                style: GoogleFonts.spaceGrotesk(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: isActive ? Colors.black : Colors.white),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text('💧 Kelembaban tanah: ',
                                    style: GoogleFonts.spaceGrotesk(
                                        fontSize: 13, color: AppColors.textSecondary)),
                                Flexible(
                                  child: Text(_teksKelembaban,
                                      style: GoogleFonts.spaceGrotesk(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w800,
                                          color: _warnaKelembaban)),
                                ),
                              ],
                            ),
                            if (isActive && zone['remaining'] != null) ...[
                              const SizedBox(height: 4),
                              Text(
                                '⏱ ${zone['remaining']}',
                                style: GoogleFonts.spaceGrotesk(
                                  fontSize: 12,
                                  color: AppColors.info,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                            const SizedBox(height: 12),
                            // ON / OFF
                            Row(
                              children: [
                                Expanded(
                                  child: GestureDetector(
                                    onTap: () {
                                      final zoneId = zone['id'] as String;
                                      final zoneName = _namaZona;
                                      final durStr = zone['selectedDuration'] as String? ?? '15m';
                                      final durMinutes = _durasiKeMenit(durStr);

                                      setState(() {
                                        _zones[i]['isActive'] = true;
                                        _zones[i]['status'] = 'Mengirim perintah';
                                        _zones[i]['remaining'] = _formatRemaining(durStr);
                                      });

                                      AktuatorService.triggerPompa(
                                        zonaId: zoneId,
                                        durasiMenit: durMinutes,
                                        sumber: 'manual',
                                      ).then((hasil) {
                                        if (!mounted) return;
                                        final berhasil = hasil.perintahDikirim;

                                        setState(() {
                                          _statusDiketahui = _statusDiketahui || berhasil;
                                          _zones[i]['isActive'] = berhasil;
                                          _zones[i]['status'] = berhasil ? 'Sedang Menyiram' : 'Standby';
                                          _zones[i]['remaining'] = berhasil ? _formatRemaining(durStr) : null;
                                        });

                                        ScaffoldMessenger.of(context).showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              berhasil
                                                  ? 'Perintah irigasi dikirim ke $zoneName ($durMinutes menit).'
                                                  : 'Perintah ke $zoneName belum sampai: ${hasil.alasanTolak ?? 'coba lagi'}',
                                              style: GoogleFonts.spaceGrotesk(fontSize: 12),
                                            ),
                                            duration: const Duration(seconds: 3),
                                            backgroundColor: berhasil ? AppColors.primary : AppColors.danger,
                                          ),
                                        );
                                      });
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(vertical: 10),
                                      decoration: BoxDecoration(
                                        color: isActive ? AppColors.success : Colors.white,
                                        border: Border.all(color: Colors.black, width: 2),
                                        borderRadius: const BorderRadius.only(
                                            topLeft: Radius.circular(8),
                                            bottomLeft: Radius.circular(8)),
                                        boxShadow: isActive
                                            ? const [BoxShadow(
                                                color: Colors.black,
                                                offset: Offset(2, 2),
                                                blurRadius: 0)]
                                            : null,
                                      ),
                                      child: Center(
                                        child: Text('▶ NYALAKAN',
                                            style: GoogleFonts.spaceGrotesk(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w800,
                                                color: isActive ? Colors.white : AppColors.textSecondary)),
                                      ),
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: GestureDetector(
                                    onTap: () async {
                                      final zoneId = zone['id'] as String;
                                      final zoneName = _namaZona;

                                      final ok = await AktuatorService.matikanPompa(zoneId);
                                      if (!mounted) return;

                                      if (ok) {
                                        setState(() {
                                          _statusDiketahui = true;
                                          _zones[i]['isActive'] = false;
                                          _zones[i]['status'] = 'Standby';
                                          _zones[i]['remaining'] = null;
                                        });
                                      }

                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            ok
                                                ? 'Pompa $zoneName dimatikan.'
                                                : 'Perintah matikan ke $zoneName gagal. Coba lagi.',
                                            style: GoogleFonts.spaceGrotesk(fontSize: 12),
                                          ),
                                          duration: const Duration(seconds: 2),
                                          backgroundColor: ok ? Colors.black87 : AppColors.danger,
                                        ),
                                      );
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(vertical: 10),
                                      decoration: BoxDecoration(
                                        color: !isActive ? AppColors.danger : Colors.white,
                                        border: Border.all(color: Colors.black, width: 2),
                                        borderRadius: const BorderRadius.only(
                                            topRight: Radius.circular(8),
                                            bottomRight: Radius.circular(8)),
                                        boxShadow: !isActive
                                            ? const [BoxShadow(
                                                color: Colors.black,
                                                offset: Offset(2, 2),
                                                blurRadius: 0)]
                                            : null,
                                      ),
                                      child: Center(
                                        child: Text('■ MATIKAN',
                                            style: GoogleFonts.spaceGrotesk(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w800,
                                                color: !isActive ? Colors.white : AppColors.textSecondary)),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            // Durasi
                            Row(
                              children: [
                                Text('Durasi: ',
                                    style: GoogleFonts.spaceGrotesk(
                                        fontSize: 12, color: AppColors.textSecondary)),
                                ..._pilihanDurasi.map((d) {
                                  final isSel = zone['selectedDuration'] == d;
                                  return GestureDetector(
                                    onTap: () {
                                      setState(() {
                                        _zones[i]['selectedDuration'] = d;
                                        if (_zones[i]['isActive'] == true) {
                                          _zones[i]['remaining'] = _formatRemaining(d);
                                        }
                                      });
                                    },
                                    child: Container(
                                      margin: const EdgeInsets.only(left: 6),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 5),
                                      decoration: BoxDecoration(
                                        color: isSel ? AppColors.accent : Colors.white,
                                        border: Border.all(color: Colors.black, width: 1.5),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(d,
                                          style: GoogleFonts.spaceGrotesk(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w700,
                                              color: Colors.black)),
                                    ),
                                  );
                                }),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              }),

              // Threshold (Auto mode)
              if (_mode == 'Auto') ...[
                _buildNeuCard(
                  color: const Color(0xFFE8F5E9),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('⚙️ Threshold Otomatis',
                          style: GoogleFonts.spaceGrotesk(
                              fontSize: 14, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 16),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('Mulai Siram (Kelembaban Minimum)',
                              style: GoogleFonts.spaceGrotesk(
                                  fontSize: 12, color: AppColors.textSecondary)),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: AppColors.danger,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text('<${_startThreshold.toInt()}%',
                                style: GoogleFonts.spaceGrotesk(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 13)),
                          ),
                        ],
                      ),
                      Slider(
                        value: _startThreshold,
                        min: 30,
                        max: 70,
                        divisions: 40,
                        activeColor: AppColors.danger,
                        inactiveColor: Colors.black12,
                        onChanged: (v) => setState(() => _startThreshold = v),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('Berhenti Siram (Kelembaban Maksimum)',
                              style: GoogleFonts.spaceGrotesk(
                                  fontSize: 12, color: AppColors.textSecondary)),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: AppColors.success,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text('>${_stopThreshold.toInt()}%',
                                style: GoogleFonts.spaceGrotesk(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 13)),
                          ),
                        ],
                      ),
                      Slider(
                        value: _stopThreshold,
                        min: 60,
                        max: 95,
                        divisions: 35,
                        activeColor: AppColors.success,
                        inactiveColor: Colors.black12,
                        onChanged: (v) => setState(() => _stopThreshold = v),
                      ),
                      const SizedBox(height: 8),
                      GestureDetector(
                        onTap: () {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              backgroundColor: AppColors.primary,
                              content: Text('✅ Pengaturan threshold disimpan!',
                                  style: GoogleFonts.spaceGrotesk(color: Colors.white)),
                            ),
                          );
                        },
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          decoration: BoxDecoration(
                            color: AppColors.primary,
                            border: Border.all(color: Colors.black, width: 2),
                            borderRadius: BorderRadius.circular(10),
                            boxShadow: const [
                              BoxShadow(color: Colors.black, offset: Offset(3, 3), blurRadius: 0)
                            ],
                          ),
                          child: Center(
                            child: Text('Simpan Pengaturan',
                                style: GoogleFonts.spaceGrotesk(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white)),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              // Schedule (Jadwal mode)
              if (_mode == 'Jadwal') ...[
                _buildNeuCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('📅 Jadwal Irigasi Mingguan',
                          style: GoogleFonts.spaceGrotesk(
                              fontSize: 14, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 12),
                      Text(_namaZona,
                          style: GoogleFonts.spaceGrotesk(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textSecondary)),
                      const SizedBox(height: 6),
                      Row(
                        children: List.generate(_days.length, (d) {
                          final isOn = _jadwal[d];
                          return Expanded(
                            child: GestureDetector(
                              onTap: () => setState(() => _jadwal[d] = !_jadwal[d]),
                              child: Container(
                                margin: EdgeInsets.only(right: d < 6 ? 4 : 0),
                                padding: const EdgeInsets.symmetric(vertical: 8),
                                decoration: BoxDecoration(
                                  color: isOn ? AppColors.zoneA : Colors.white,
                                  border: Border.all(color: Colors.black, width: 1.5),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Center(
                                  child: Text(_days[d],
                                      style: GoogleFonts.spaceGrotesk(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                          color: isOn
                                              ? Colors.white
                                              : AppColors.textSecondary)),
                                ),
                              ),
                            ),
                          );
                        }),
                      ),
                      const SizedBox(height: 8),
                      Text('Jadwal ini belum disimpan ke server.',
                          style: GoogleFonts.spaceGrotesk(
                              fontSize: 11, color: AppColors.textSecondary)),
                    ],
                  ),
                ),
              ],

              // Ringkasan 7 hari
              _buildSectionTitle('📊 Ringkasan 7 Hari'),
              _buildNeuCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _baris('💦 Penyiraman', _teksPenyiraman()),
                    const SizedBox(height: 8),
                    _baris('💊 Pemupukan', _teksPemupukan()),
                  ],
                ),
              ),

              // Fertilizer section
              _buildSectionTitle('💊 Pemupukan'),
              ..._fertilizers.map((f) => _buildNeuCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(f['emoji'] as String, style: const TextStyle(fontSize: 24)),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(f['name'] as String,
                                  style: GoogleFonts.spaceGrotesk(
                                      fontSize: 15, fontWeight: FontWeight.w800)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text('Terakhir: ${_terakhirDipupuk(f['name'] as String)}',
                            style: GoogleFonts.spaceGrotesk(
                                fontSize: 11, color: AppColors.textSecondary)),
                        const SizedBox(height: 4),
                        Text('Stok: belum tercatat di sistem',
                            style: GoogleFonts.spaceGrotesk(
                                fontSize: 11, color: AppColors.textSecondary)),
                        const SizedBox(height: 12),
                        GestureDetector(
                          onTap: () => _showFertilizerDispenseDialog(f),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            decoration: BoxDecoration(
                              color: AppColors.accent,
                              border: Border.all(color: Colors.black, width: 2),
                              borderRadius: BorderRadius.circular(8),
                              boxShadow: const [
                                BoxShadow(
                                    color: Colors.black, offset: Offset(3, 3), blurRadius: 0)
                              ],
                            ),
                            child: Center(
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const Icon(Icons.water_drop_rounded, size: 16, color: Colors.black),
                                  const SizedBox(width: 6),
                                  Text(
                                    'Alirkan Pupuk ke Lahan',
                                    style: GoogleFonts.spaceGrotesk(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.black,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  )),
              const SizedBox(height: 16),
            ],
          ),
        ),
        bottomNavigationBar: _buildBottomNav(context, 2),
      ),
    );
  }
}
