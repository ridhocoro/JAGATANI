import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:jaga_tani/core/theme/app_colors.dart';
import 'package:jaga_tani/data/services/history_service.dart';
import 'package:jaga_tani/data/services/mqtt_service.dart';
import 'package:jaga_tani/data/services/zona_service.dart';

class MonitoringScreen extends StatefulWidget {
  const MonitoringScreen({super.key});
  @override
  State<MonitoringScreen> createState() => _MonitoringScreenState();
}

class _MonitoringScreenState extends State<MonitoringScreen> {
  int _selectedTab = 0;
  int _selectedZone = 0;
  final List<String> _tabs = ['24 Jam', '7 Hari', '30 Hari'];
  final List<String> _zones = ['Zona A'];

  final MqttService _mqtt = MqttService();
  List<HourlyWeatherPoint> _hourly = [];
  bool _loading = false;

  // Data zona dari backend. null berarti server tidak bisa dihubungi.
  SensorTerbaru? _sensor;
  RingkasanLaporan? _ringkasan;
  bool _zonaLoaded = false;

  static const List<int> _tabDays = [1, 7, 30];
  static const List<int> _tabHours = [24, 168, 720];

  int get _hours => _tabHours[_selectedTab];

  @override
  void initState() {
    super.initState();
    _mqtt.addListener(_onMqttUpdate);
    _load();
  }

  @override
  void dispose() {
    _mqtt.removeListener(_onMqttUpdate);
    super.dispose();
  }

  void _onMqttUpdate() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    _loading = true;
    final hourlyFuture = HistoryService.fetchHourly(pastDays: _tabDays[_selectedTab]);
    final sensorFuture = ZonaService.fetchSensorTerbaru();
    final ringkasanFuture = ZonaService.fetchRingkasan(hari: 30);
    final data = await hourlyFuture;
    final sensor = await sensorFuture;
    final ringkasan = await ringkasanFuture;
    if (mounted) {
      setState(() {
        _hourly = data;
        _sensor = sensor;
        _ringkasan = ringkasan;
        _zonaLoaded = true;
        _loading = false;
      });
    }
  }

  /// Nilai sensor hanya ditampilkan jika server dapat dihubungi dan sensor tersedia.
  String _fmtSensor(double? nilai, String satuan) {
    final s = _sensor;
    if (s == null || !s.tersedia || nilai == null) return '--';
    return '${nilai.toStringAsFixed(1)}$satuan';
  }

  String get _statusZona {
    if (!_zonaLoaded) return 'Memuat data zona...';
    final s = _sensor;
    if (s == null) return 'Server offline. Data sensor tidak bisa dimuat.';
    if (!s.tersedia) return s.pesan ?? 'Data sensor belum tersedia.';
    final umur = s.umurMenit;
    if (umur == null) return 'Data sensor Zona A tersedia.';
    return 'Data sensor Zona A diterima ${umur.round()} menit lalu.';
  }

  String get _durasiSiram {
    final r = _ringkasan;
    return r == null ? '--' : '${r.totalDurasiMenit} mnt';
  }

  /// Total curah hujan dari data Open-Meteo pada rentang tab yang dipilih.
  String get _curahHujan {
    final w = _windowWeather;
    if (w.isEmpty) return '--';
    final total = w.fold<double>(0, (sum, p) => sum + p.precipitation);
    return '${total.toStringAsFixed(1)} mm';
  }

  String _fmtTime(DateTime t) => _selectedTab == 0
      ? '${t.hour.toString().padLeft(2, '0')}:00'
      : '${t.day}/${t.month}';

  List<HourlyWeatherPoint> get _windowWeather {
    final cutoff = DateTime.now().subtract(Duration(hours: _hours));
    return _hourly.where((p) => p.time.isAfter(cutoff)).toList();
  }

  List<FlSpot> get _soilSpots {
    final pts = _mqtt.soilHourly(hours: _hours);
    return List.generate(pts.length, (i) => FlSpot(i.toDouble(), pts[i].value));
  }

  List<String> get _soilLabels =>
      _mqtt.soilHourly(hours: _hours).map((p) => _fmtTime(p.time)).toList();

  List<FlSpot> get _tempSpots {
    final w = _windowWeather;
    return List.generate(w.length, (i) => FlSpot(i.toDouble(), w[i].temperature));
  }

  List<FlSpot> get _humSpots {
    final w = _windowWeather;
    return List.generate(w.length, (i) => FlSpot(i.toDouble(), w[i].humidity));
  }

  List<String> get _weatherLabels =>
      _windowWeather.map((p) => _fmtTime(p.time)).toList();

  List<TableRow> _historyRows() {
    final rows = _windowWeather.reversed.take(8).toList();
    return List.generate(rows.length, (i) {
      final p = rows[i];
      return TableRow(
        decoration: BoxDecoration(
            color: i.isEven ? Colors.white : const Color(0xFFFAFAF8)),
        children: [
          '${p.time.hour.toString().padLeft(2, '0')}:00',
          '${p.temperature.toStringAsFixed(1)}°C',
          '${p.humidity.toStringAsFixed(0)}%',
          '${p.precipitation.toStringAsFixed(1)}mm',
        ]
            .map((v) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                  child: Text(v,
                      style: GoogleFonts.spaceGrotesk(
                          fontSize: 12, fontWeight: FontWeight.w500)),
                ))
            .toList(),
      );
    });
  }

  Widget _buildNeuTab(String label, int index) {
    final isSelected = _selectedTab == index;
    return GestureDetector(
      onTap: () {
        setState(() => _selectedTab = index);
        _load();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.accent : Colors.white,
          border: Border.all(color: Colors.black, width: 2),
          borderRadius: BorderRadius.circular(8),
          boxShadow: isSelected
              ? const [BoxShadow(color: Colors.black, offset: Offset(3, 3), blurRadius: 0)]
              : null,
        ),
        child: Text(
          label,
          style: GoogleFonts.spaceGrotesk(
              fontWeight: FontWeight.w700,
              fontSize: 13,
              color: isSelected ? Colors.black : AppColors.textSecondary),
        ),
      ),
    );
  }

  Widget _buildZoneChip(String label, int index) {
    final isSelected = _selectedZone == index;
    return GestureDetector(
      onTap: () => setState(() => _selectedZone = index),
      child: Container(
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.primary : Colors.white,
          border: Border.all(color: Colors.black, width: 1.5),
          borderRadius: BorderRadius.circular(20),
          boxShadow: isSelected
              ? const [BoxShadow(color: Colors.black, offset: Offset(2, 2), blurRadius: 0)]
              : null,
        ),
        child: Text(
          label,
          style: GoogleFonts.spaceGrotesk(
              fontWeight: FontWeight.w700,
              fontSize: 12,
              color: isSelected ? Colors.white : AppColors.textSecondary),
        ),
      ),
    );
  }

  Widget _buildStatCard(String emoji, String value, String label) {
    return Expanded(
      child: Container(
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: Colors.black, width: 1.5),
          borderRadius: BorderRadius.circular(10),
          boxShadow: const [
            BoxShadow(color: Colors.black, offset: Offset(2, 2), blurRadius: 0)
          ],
        ),
        child: Column(
          children: [
            Text(emoji, style: const TextStyle(fontSize: 18)),
            const SizedBox(height: 4),
            Text(value,
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 13, fontWeight: FontWeight.w800, color: AppColors.textPrimary)),
            Text(label,
                textAlign: TextAlign.center,
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 9, color: AppColors.textSecondary)),
          ],
        ),
      ),
    );
  }

  Widget _buildNeuCard({required Widget child, Color? color}) {
    return Container(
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
  }

  Widget _buildChartOrEmpty(List<FlSpot> spots, List<String> labels,
      Color color, String title, String emptyText) {
    if (spots.isEmpty) {
      return _buildNeuCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 14, fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            Text(_loading ? 'Memuat data...' : emptyText,
                style: GoogleFonts.spaceGrotesk(
                    fontSize: 12, color: AppColors.textSecondary)),
          ],
        ),
      );
    }
    return _buildLineChart(spots, color, title, labels);
  }

  Widget _buildLineChart(
      List<FlSpot> spots, Color lineColor, String label, List<String> xLabels) {
    return _buildNeuCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: GoogleFonts.spaceGrotesk(
                  fontSize: 14, fontWeight: FontWeight.w800)),
          const SizedBox(height: 12),
          SizedBox(
            height: 160,
            child: LineChart(
              LineChartData(
                lineTouchData: LineTouchData(
                  touchTooltipData: LineTouchTooltipData(
                    getTooltipItems: (touchedSpots) {
                      return touchedSpots.map((spot) {
                        return LineTooltipItem(
                          '${spot.y.toStringAsFixed(2)}${label.contains('Suhu') ? '°C' : '%'}',
                          GoogleFonts.spaceGrotesk(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                          ),
                        );
                      }).toList();
                    },
                  ),
                ),
                gridData: FlGridData(
                  show: true,
                  drawVerticalLine: false,
                  getDrawingHorizontalLine: (v) =>
                      FlLine(color: Colors.black12, strokeWidth: 1),
                ),
                borderData: FlBorderData(
                  show: true,
                  border: Border.all(color: Colors.black26, width: 1),
                ),
                titlesData: FlTitlesData(
                  leftTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 32,
                      getTitlesWidget: (v, m) => Text(
                        v.toInt().toString(),
                        style: GoogleFonts.spaceGrotesk(
                            fontSize: 9, color: AppColors.textSecondary),
                      ),
                    ),
                  ),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      interval: (spots.length / 6).ceilToDouble().clamp(1.0, 1000.0),
                      getTitlesWidget: (v, m) => Text(
                        (v.toInt() >= 0 && v.toInt() < xLabels.length)
                            ? xLabels[v.toInt()]
                            : '',
                        style: GoogleFonts.spaceGrotesk(
                            fontSize: 9, color: AppColors.textSecondary),
                      ),
                    ),
                  ),
                  rightTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false)),
                  topTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false)),
                ),
                lineBarsData: [
                  LineChartBarData(
                    spots: spots,
                    isCurved: true,
                    color: lineColor,
                    barWidth: 2.5,
                    dotData: FlDotData(
                      show: true,
                      getDotPainter: (s, x, b, i) => FlDotCirclePainter(
                          radius: 3,
                          color: Colors.white,
                          strokeColor: lineColor,
                          strokeWidth: 2),
                    ),
                    belowBarData: BarAreaData(
                      show: true,
                      color: lineColor.withOpacity(0.1),
                    ),
                  ),
                ],
                minY: spots.map((s) => s.y).reduce((a, b) => a < b ? a : b) - 5,
                maxY: spots.map((s) => s.y).reduce((a, b) => a > b ? a : b) + 5,
              ),
            ),
          ),
        ],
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
        title: Text('📊 Monitoring Sensor',
            style: GoogleFonts.spaceGrotesk(
                color: Colors.white, fontWeight: FontWeight.w800, fontSize: 18)),
        actions: [
          IconButton(
              icon: const Icon(Icons.refresh, color: Colors.white),
              onPressed: _load),
        ],
      ),
      body: Column(
        children: [
          // Time tab selector
          Container(
            color: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                Row(
                    children: List.generate(_tabs.length,
                        (i) => Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: _buildNeuTab(_tabs[i], i),
                            ))),
              ],
            ),
          ),

          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Status data zona dari backend
                  Text(_statusZona,
                      style: GoogleFonts.spaceGrotesk(
                          fontSize: 11, color: AppColors.textSecondary)),
                  const SizedBox(height: 8),

                  // Summary stats
                  Row(
                    children: [
                      _buildStatCard('🌡️', _fmtSensor(_sensor?.suhuUdara, '°C'), 'Suhu Udara'),
                      _buildStatCard('💧', _fmtSensor(_sensor?.kelembabanUdara, '%'), 'Kelemb. Udara'),
                      _buildStatCard('🌧️', _curahHujan, 'Hujan ${_tabs[_selectedTab]}'),
                      _buildStatCard('💦', _durasiSiram, 'Durasi siram 30 hari'),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Zone filter
                  Text('Filter Zona',
                      style: GoogleFonts.spaceGrotesk(
                          fontSize: 13, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: List.generate(
                          _zones.length, (i) => _buildZoneChip(_zones[i], i)),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Charts
                  _buildChartOrEmpty(_soilSpots, _soilLabels, AppColors.sensorHumid,
                      '💧 Kelembaban Tanah (%) - Sensor',
                      'Belum ada data sensor tanah. Riwayat dimulai sejak aplikasi terhubung ke sensor.'),
                  _buildChartOrEmpty(_tempSpots, _weatherLabels, AppColors.sensorTemp,
                      '🌡️ Suhu Udara (°C) - Open-Meteo',
                      'Data Open-Meteo belum tersedia.'),
                  _buildChartOrEmpty(_humSpots, _weatherLabels, const Color(0xFF009688),
                      '🌬️ Kelembaban Udara (%) - Open-Meteo',
                      'Data Open-Meteo belum tersedia.'),

                  // Data table
                  _buildNeuCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('🗂 Data Historis',
                            style: GoogleFonts.spaceGrotesk(
                                fontSize: 14, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 12),
                        Table(
                          columnWidths: const {
                            0: FlexColumnWidth(2),
                            1: FlexColumnWidth(1.5),
                            2: FlexColumnWidth(1.5),
                            3: FlexColumnWidth(1),
                          },
                          border: TableBorder(
                            horizontalInside: BorderSide(
                                color: Colors.black.withOpacity(0.1), width: 1),
                          ),
                          children: [
                            TableRow(
                              decoration:
                                  const BoxDecoration(color: Color(0xFFF5F5F0)),
                              children: ['Waktu', 'Suhu', 'Kelemb. Udara', 'Hujan']
                                  .map((h) => Padding(
                                        padding: const EdgeInsets.symmetric(
                                            vertical: 8, horizontal: 4),
                                        child: Text(h,
                                            style: GoogleFonts.spaceGrotesk(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w800,
                                                color: AppColors.textSecondary)),
                                      ))
                                  .toList(),
                            ),
                            ..._historyRows(),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: _buildBottomNav(context, 1),
    ),
  );
}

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
                            BoxShadow(
                                color: Colors.black,
                                offset: Offset(2, 2),
                                blurRadius: 0)
                          ],
                        )
                      : null,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(item['icon'] as IconData,
                          color: isSelected ? Colors.black : AppColors.textSecondary,
                          size: 22),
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
}