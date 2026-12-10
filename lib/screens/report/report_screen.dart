import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:iconsax/iconsax.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:jaga_tani/core/theme/app_colors.dart';
import 'package:jaga_tani/data/services/zona_service.dart';

const List<String> _namaBulan = [
  'Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'
];
const List<String> _namaHari = ['Sen', 'Sel', 'Rab', 'Kam', 'Jum', 'Sab', 'Min'];
const String _jenisPenyiraman = 'pompa_irigasi';
const String _jenisPupuk = 'pupuk';

String _labelJenis(String jenis) {
  switch (jenis) {
    case _jenisPenyiraman:
      return 'Penyiraman';
    case _jenisPupuk:
      return 'Pemupukan';
    default:
      return jenis.isEmpty ? '-' : jenis;
  }
}

String _formatDurasi(int menit) {
  if (menit < 60) return '$menit mnt';
  return '${menit ~/ 60}j ${menit % 60}m';
}

String _formatWaktu(String raw) {
  final t = DateTime.tryParse(raw);
  if (t == null) return raw.isEmpty ? '-' : raw;
  final l = t.toLocal();
  final tanggal = '${l.day.toString().padLeft(2, '0')} ${_namaBulan[l.month - 1]} ${l.year}';
  final jam = '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
  return '$tanggal $jam';
}

/// Detail singkat satu aksi: dosis pupuk, atau durasi penyiraman.
String _detailAksi(AksiLaporan aksi) {
  if (aksi.adalahPupuk) {
    final bagian = [aksi.jenisPupuk, aksi.dosis]
        .where((e) => e != null && e.isNotEmpty)
        .join(' • ');
    return bagian.isEmpty ? '-' : bagian;
  }
  final menit = aksi.durasiMenit;
  return menit == null ? '-' : _formatDurasi(menit);
}

class _DurasiHarian {
  final List<String> labels;
  final List<double> nilai;
  const _DurasiHarian(this.labels, this.nilai);
}

/// Total durasi penyiraman (menit) per hari untuk 7 hari terakhir, dari riwayat nyata.
_DurasiHarian _hitungDurasiHarian(List<AksiLaporan> riwayat, {int jumlahHari = 7}) {
  final now = DateTime.now();
  final awal = DateTime(now.year, now.month, now.day);
  final tanggal = List.generate(
    jumlahHari,
    (i) => awal.subtract(Duration(days: jumlahHari - 1 - i)),
  );
  final nilai = List<double>.filled(jumlahHari, 0);
  for (final a in riwayat) {
    final menit = a.durasiMenit;
    if (a.jenis != _jenisPenyiraman || menit == null) continue;
    final t = DateTime.tryParse(a.waktu);
    if (t == null) continue;
    final l = t.toLocal();
    final idx = tanggal.indexWhere(
      (h) => h.year == l.year && h.month == l.month && h.day == l.day,
    );
    if (idx >= 0) nilai[idx] += menit.toDouble();
  }
  return _DurasiHarian(
    tanggal.map((d) => _namaHari[d.weekday - 1]).toList(),
    nilai,
  );
}

class ReportScreen extends StatefulWidget {
  const ReportScreen({super.key});

  @override
  State<ReportScreen> createState() => _ReportScreenState();
}

class _ReportScreenState extends State<ReportScreen> {
  bool _memuat = true;
  RingkasanLaporan? _ringkasan;
  LahanInfo? _lahan;

  @override
  void initState() {
    super.initState();
    _muatData();
  }

  Future<void> _muatData() async {
    final ringkasanF = ZonaService.fetchRingkasan();
    final lahanF = ZonaService.fetchZonaAktif();
    final ringkasan = await ringkasanF;
    final lahan = await lahanF;
    if (!mounted) return;
    setState(() {
      _ringkasan = ringkasan;
      _lahan = lahan;
      _memuat = false;
    });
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
          elevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back, color: Colors.white),
            onPressed: () {
              if (context.canPop()) {
                context.pop();
              } else {
                context.go('/dashboard');
              }
            },
          ),
          title: Text(
            '📊 Laporan Lahan',
            style: GoogleFonts.spaceGrotesk(
              fontWeight: FontWeight.w800,
              fontSize: 20,
              color: Colors.white,
            ),
          ),
          actions: [
            IconButton(
              icon: const Icon(Iconsax.share, color: Colors.white),
              onPressed: _shareReport,
            ),
          ],
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: _buildIsi(),
        ),
      ),
    );
  }

  Widget _buildIsi() {
    if (_memuat) return _buildStatus('Memuat...');
    final ringkasan = _ringkasan;
    if (ringkasan == null) {
      return _buildStatus(
        'Server offline',
        sub: 'Ketuk untuk mencoba lagi',
        onTap: () {
          setState(() => _memuat = true);
          _muatData();
        },
      );
    }
    final harian = _hitungDurasiHarian(ringkasan.riwayat);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSummaryCards(ringkasan),
        const SizedBox(height: 20),
        _buildBarChart(harian),
        const SizedBox(height: 20),
        _buildLineChart(),
        const SizedBox(height: 20),
        _buildZonePerformanceTable(ringkasan),
        const SizedBox(height: 20),
        _buildExportButton(),
        const SizedBox(height: 20),
        _buildActivityLog(ringkasan.riwayat),
        const SizedBox(height: 20),
      ],
    );
  }

  Widget _buildStatus(String judul, {String? sub, VoidCallback? onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: AppColors.surface,
          border: Border.all(color: Colors.black, width: 2),
          borderRadius: BorderRadius.circular(12),
          boxShadow: const [BoxShadow(color: Colors.black, offset: Offset(4, 4), blurRadius: 0)],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              judul,
              style: GoogleFonts.spaceGrotesk(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
            if (sub != null) ...[
              const SizedBox(height: 4),
              Text(
                sub,
                style: GoogleFonts.spaceGrotesk(fontSize: 12, color: AppColors.textSecondary),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // ─── Summary Cards ────────────────────────────────────────────────────────────
  Widget _buildSummaryCards(RingkasanLaporan r) {
    final cards = <Map<String, String>>[
      {'icon': '💧', 'label': 'Penyiraman', 'value': '${r.jumlahPenyiraman} kali'},
      {'icon': '⏱️', 'label': 'Durasi Irigasi', 'value': _formatDurasi(r.totalDurasiMenit)},
      {'icon': '💊', 'label': 'Pemupukan', 'value': '${r.jumlahPemupukan} kali'},
    ];
    final subtitle = '${r.hari} hari terakhir';
    return SizedBox(
      height: 120,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        itemCount: cards.length,
        itemBuilder: (context, index) {
          final card = cards[index];
          return Container(
            width: 155,
            margin: const EdgeInsets.only(right: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.surface,
              border: Border.all(color: Colors.black, width: 2),
              borderRadius: BorderRadius.circular(12),
              boxShadow: const [
                BoxShadow(color: Colors.black, offset: Offset(4, 4), blurRadius: 0),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(card['icon']!, style: const TextStyle(fontSize: 20)),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        card['label']!,
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textSecondary,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const Spacer(),
                Text(
                  card['value']!,
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  // ─── Bar Chart ────────────────────────────────────────────────────────────────
  Widget _buildBarChart(_DurasiHarian harian) {
    final maks = harian.nilai.fold<double>(0, (p, e) => e > p ? e : p);
    final adaData = maks > 0;
    final interval = (maks / 4).ceilToDouble();

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: Colors.black, width: 2),
        borderRadius: BorderRadius.circular(12),
        boxShadow: const [BoxShadow(color: Colors.black, offset: Offset(4, 4), blurRadius: 0)],
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '💧 Durasi Penyiraman Harian (menit)',
            style: GoogleFonts.spaceGrotesk(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '7 hari terakhir',
            style: GoogleFonts.spaceGrotesk(
              fontSize: 12,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 16),
          if (!adaData)
            SizedBox(
              height: 200,
              child: Center(
                child: Text(
                  'Belum ada data',
                  style: GoogleFonts.spaceGrotesk(fontSize: 13, color: AppColors.textSecondary),
                ),
              ),
            )
          else
            SizedBox(
              height: 200,
              child: BarChart(
                BarChartData(
                  alignment: BarChartAlignment.spaceAround,
                  maxY: interval * 4,
                  minY: 0,
                  barTouchData: BarTouchData(
                    touchTooltipData: BarTouchTooltipData(
                      getTooltipItem: (group, groupIndex, rod, rodIndex) {
                        return BarTooltipItem(
                          '${rod.toY.toInt()} mnt',
                          GoogleFonts.spaceGrotesk(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                          ),
                        );
                      },
                    ),
                  ),
                  titlesData: FlTitlesData(
                    show: true,
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        getTitlesWidget: (value, meta) {
                          final idx = value.toInt();
                          if (idx < 0 || idx >= harian.labels.length) return const SizedBox();
                          return Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              harian.labels[idx],
                              style: GoogleFonts.spaceGrotesk(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 40,
                        interval: interval,
                        getTitlesWidget: (value, meta) {
                          return Text(
                            '${value.toInt()}',
                            style: GoogleFonts.spaceGrotesk(fontSize: 10, color: AppColors.textSecondary),
                          );
                        },
                      ),
                    ),
                    topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                    rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  ),
                  gridData: FlGridData(
                    show: true,
                    drawVerticalLine: false,
                    horizontalInterval: interval,
                    getDrawingHorizontalLine: (value) => FlLine(
                      color: Colors.black12,
                      strokeWidth: 1,
                      dashArray: [4, 4],
                    ),
                  ),
                  borderData: FlBorderData(show: false),
                  barGroups: List.generate(harian.nilai.length, (index) {
                    return BarChartGroupData(
                      x: index,
                      barRods: [
                        BarChartRodData(
                          toY: harian.nilai[index],
                          color: const Color(0xFF2196F3),
                          width: 28,
                          borderRadius: const BorderRadius.only(
                            topLeft: Radius.circular(4),
                            topRight: Radius.circular(4),
                          ),
                          borderSide: const BorderSide(color: Colors.black, width: 1.5),
                        ),
                      ],
                    );
                  }),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ─── Line Chart (kelembaban tanah) ────────────────────────────────────────────
  // Server hanya memberi nilai kelembaban terbaru, belum ada riwayat, jadi grafik tidak diisi.
  Widget _buildLineChart() {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: Colors.black, width: 2),
        borderRadius: BorderRadius.circular(12),
        boxShadow: const [BoxShadow(color: Colors.black, offset: Offset(4, 4), blurRadius: 0)],
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '📈 Tren Kelembaban Tanah (%)',
            style: GoogleFonts.spaceGrotesk(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 200,
            child: Center(
              child: Text(
                'Belum ada data',
                style: GoogleFonts.spaceGrotesk(fontSize: 13, color: AppColors.textSecondary),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ─── Zone Performance Table ───────────────────────────────────────────────────
  Widget _buildZonePerformanceTable(RingkasanLaporan r) {
    final zona = _lahan;
    const kolom = ['Zona', 'Tanaman', 'Siram', 'Durasi', 'Pupuk'];
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: Colors.black, width: 2),
        borderRadius: BorderRadius.circular(12),
        boxShadow: const [BoxShadow(color: Colors.black, offset: Offset(4, 4), blurRadius: 0)],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              'Performa per Zona',
              style: GoogleFonts.spaceGrotesk(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
          ),
          // Header
          Container(
            color: AppColors.primary,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                for (var i = 0; i < kolom.length; i++)
                  Expanded(
                    child: Text(
                      kolom[i],
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                      textAlign: i == 0 ? TextAlign.left : TextAlign.center,
                    ),
                  ),
              ],
            ),
          ),
          // Satu baris: Zona A
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    zona?.nama ?? '-',
                    style: GoogleFonts.spaceGrotesk(fontSize: 11, fontWeight: FontWeight.w700),
                  ),
                ),
                Expanded(
                  child: Text(
                    zona?.tanaman ?? '-',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.spaceGrotesk(fontSize: 11),
                  ),
                ),
                Expanded(
                  child: Text(
                    '${r.jumlahPenyiraman}',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 11,
                      color: const Color(0xFF2196F3),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    _formatDurasi(r.totalDurasiMenit),
                    textAlign: TextAlign.center,
                    style: GoogleFonts.spaceGrotesk(fontSize: 11),
                  ),
                ),
                Expanded(
                  child: Text(
                    '${r.jumlahPemupukan}',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.spaceGrotesk(fontSize: 11),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
        ],
      ),
    );
  }

  // ─── Export Button ────────────────────────────────────────────────────────────
  Widget _buildExportButton() {
    return GestureDetector(
      onTap: _exportPdf,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 16),
        decoration: BoxDecoration(
          color: AppColors.accent,
          border: Border.all(color: Colors.black, width: 2),
          borderRadius: BorderRadius.circular(12),
          boxShadow: const [BoxShadow(color: Colors.black, offset: Offset(4, 4), blurRadius: 0)],
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Text('⬇️', style: TextStyle(fontSize: 20)),
            const SizedBox(width: 8),
            Text(
              'Export PDF',
              style: GoogleFonts.spaceGrotesk(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: Colors.black,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ─── Riwayat Aksi ─────────────────────────────────────────────────────────────
  Widget _buildActivityLog(List<AksiLaporan> riwayat) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: Colors.black, width: 2),
        borderRadius: BorderRadius.circular(12),
        boxShadow: const [BoxShadow(color: Colors.black, offset: Offset(4, 4), blurRadius: 0)],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              'Riwayat Aksi',
              style: GoogleFonts.spaceGrotesk(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
          ),
          const Divider(height: 1, color: Colors.black26),
          if (riwayat.isEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'Belum ada data',
                style: GoogleFonts.spaceGrotesk(fontSize: 13, color: AppColors.textSecondary),
              ),
            )
          else
            ...riwayat.asMap().entries.map((entry) {
              final idx = entry.key;
              final aksi = entry.value;
              final isLast = idx == riwayat.length - 1;
              final pupuk = aksi.adalahPupuk;
              final detail = _detailAksi(aksi);
              return GestureDetector(
                onTap: () => _showAksiDetail(aksi),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  decoration: BoxDecoration(
                    border: isLast
                        ? null
                        : const Border(bottom: BorderSide(color: Colors.black12)),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: pupuk ? const Color(0xFFFFF3E0) : const Color(0xFFE3F2FD),
                          border: Border.all(color: Colors.black, width: 1.5),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Center(
                          child: Text(
                            pupuk ? '💊' : '💧',
                            style: const TextStyle(fontSize: 18),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  _labelJenis(aksi.jenis),
                                  style: GoogleFonts.spaceGrotesk(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                if (aksi.status.isNotEmpty) ...[
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: AppColors.success.withOpacity(0.15),
                                      border: Border.all(color: AppColors.success, width: 1),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      aksi.status,
                                      style: GoogleFonts.spaceGrotesk(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.success,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              detail == '-'
                                  ? _formatWaktu(aksi.waktu)
                                  : '${_formatWaktu(aksi.waktu)} • $detail',
                              style: GoogleFonts.spaceGrotesk(
                                fontSize: 11,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(Iconsax.arrow_right_3, size: 16, color: Colors.black38),
                    ],
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }

  void _shareReport() {
    final r = _ringkasan;
    if (r == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Membagikan ringkasan laporan ${r.hari} hari terakhir... 📤',
          style: GoogleFonts.spaceGrotesk(fontWeight: FontWeight.w700),
        ),
        backgroundColor: AppColors.primary,
        action: SnackBarAction(
          label: 'Export PDF',
          textColor: AppColors.accent,
          onPressed: _exportPdf,
        ),
      ),
    );
  }

  void _showAksiDetail(AksiLaporan aksi) {
    final pupuk = aksi.adalahPupuk;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Colors.black, width: 2),
        ),
        backgroundColor: Colors.white,
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: pupuk ? const Color(0xFFFFF3E0) : const Color(0xFFE3F2FD),
                border: Border.all(color: Colors.black, width: 1.5),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(pupuk ? '💊' : '💧', style: const TextStyle(fontSize: 22)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Detail ${_labelJenis(aksi.jenis)}',
                style: GoogleFonts.spaceGrotesk(fontSize: 17, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildDetailRow('Waktu', _formatWaktu(aksi.waktu)),
            if (pupuk) ...[
              _buildDetailRow('Jenis Pupuk', aksi.jenisPupuk?.isNotEmpty == true ? aksi.jenisPupuk! : '-'),
              _buildDetailRow('Dosis', aksi.dosis?.isNotEmpty == true ? aksi.dosis! : '-'),
            ],
            if (!pupuk)
              _buildDetailRow('Durasi', aksi.durasiMenit != null ? _formatDurasi(aksi.durasiMenit!) : '-'),
            _buildDetailRow('Status', aksi.status.isEmpty ? '-' : aksi.status),
            _buildDetailRow('Sumber', aksi.sumber.isEmpty ? '-' : aksi.sumber),
          ],
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            child: Text('Tutup', style: GoogleFonts.spaceGrotesk(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  Widget _buildDetailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: GoogleFonts.spaceGrotesk(fontSize: 12, color: AppColors.textSecondary)),
          Text(value, style: GoogleFonts.spaceGrotesk(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
        ],
      ),
    );
  }

  Future<void> _exportPdf() async {
    final r = _ringkasan;
    if (r == null) return;
    final zona = _lahan;
    final periode = '${r.hari} hari terakhir';
    try {
      final pdf = pw.Document();

      pdf.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(32),
          build: (pw.Context context) {
            return [
              // Header
              pw.Container(
                padding: const pw.EdgeInsets.only(bottom: 16),
                decoration: const pw.BoxDecoration(
                  border: pw.Border(bottom: pw.BorderSide(width: 2, color: PdfColors.green900)),
                ),
                child: pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(
                          'JAGA TANI - SMART AGRICULTURE',
                          style: pw.TextStyle(
                            fontSize: 18,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.green900,
                          ),
                        ),
                        pw.SizedBox(height: 4),
                        pw.Text(
                          'Laporan Kinerja Lahan & Manajemen Irigasi',
                          style: const pw.TextStyle(fontSize: 12, color: PdfColors.grey700),
                        ),
                      ],
                    ),
                    pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.end,
                      children: [
                        pw.Text(
                          'Periode: $periode',
                          style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
                        ),
                        pw.SizedBox(height: 2),
                        pw.Text(
                          'Dibuat: ${DateTime.now().day}/${DateTime.now().month}/${DateTime.now().year}',
                          style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey600),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              pw.SizedBox(height: 20),

              // Summary Section
              pw.Text('1. Ringkasan', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 8),
              pw.TableHelper.fromTextArray(
                headers: ['Parameter', 'Nilai Tercatat', 'Keterangan'],
                data: [
                  ['Penyiraman', '${r.jumlahPenyiraman} kali', periode],
                  ['Durasi Irigasi', _formatDurasi(r.totalDurasiMenit), periode],
                  ['Pemupukan', '${r.jumlahPemupukan} kali', periode],
                ],
                headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColors.white),
                headerDecoration: const pw.BoxDecoration(color: PdfColors.green800),
                cellHeight: 28,
                cellAlignments: {
                  0: pw.Alignment.centerLeft,
                  1: pw.Alignment.center,
                  2: pw.Alignment.centerLeft,
                },
              ),
              pw.SizedBox(height: 20),

              // Zone Performance Table
              pw.Text('2. Performa Irigasi per Zona Lahan', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 8),
              pw.TableHelper.fromTextArray(
                headers: ['Zona', 'Tanaman', 'Penyiraman', 'Durasi Irigasi', 'Pemupukan'],
                data: [
                  [
                    zona?.nama ?? '-',
                    zona?.tanaman ?? '-',
                    '${r.jumlahPenyiraman} kali',
                    _formatDurasi(r.totalDurasiMenit),
                    '${r.jumlahPemupukan} kali',
                  ],
                ],
                headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColors.white),
                headerDecoration: const pw.BoxDecoration(color: PdfColors.green800),
                cellHeight: 28,
                cellAlignments: {
                  0: pw.Alignment.centerLeft,
                  1: pw.Alignment.center,
                  2: pw.Alignment.center,
                  3: pw.Alignment.center,
                  4: pw.Alignment.center,
                },
              ),
              pw.SizedBox(height: 20),

              // Activity History Log
              pw.Text('3. Riwayat Aksi', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 8),
              pw.TableHelper.fromTextArray(
                headers: ['Waktu', 'Jenis', 'Detail', 'Status', 'Sumber'],
                data: r.riwayat.map((a) => [
                  _formatWaktu(a.waktu),
                  _labelJenis(a.jenis),
                  _detailAksi(a),
                  a.status.isEmpty ? '-' : a.status,
                  a.sumber.isEmpty ? '-' : a.sumber,
                ]).toList(),
                headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColors.white),
                headerDecoration: const pw.BoxDecoration(color: PdfColors.green800),
                cellHeight: 28,
                cellAlignments: {
                  0: pw.Alignment.centerLeft,
                  1: pw.Alignment.center,
                  2: pw.Alignment.center,
                  3: pw.Alignment.center,
                  4: pw.Alignment.center,
                },
              ),

              pw.SizedBox(height: 30),
              pw.Divider(color: PdfColors.grey400),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text('Jaga Tani Mobile IoT Gateway • Otomasi Berbasis Edge AI', style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey600)),
                  pw.Text(
                    r.catatan.isEmpty ? '' : 'Catatan: ${r.catatan}',
                    style: pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
                  ),
                ],
              ),
            ];
          },
        ),
      );

      await Printing.layoutPdf(
        onLayout: (PdfPageFormat format) async => pdf.save(),
        name: 'Laporan_JagaTani_${r.hari}hari.pdf',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Gagal mengekspor PDF: $e', style: GoogleFonts.spaceGrotesk()),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    }
  }
}
