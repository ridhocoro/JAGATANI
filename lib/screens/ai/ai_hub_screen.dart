import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:jaga_tani/core/constants/app_constants.dart';
import 'package:jaga_tani/core/theme/app_colors.dart';
import 'package:jaga_tani/data/services/zona_service.dart';

class AiHubScreen extends StatefulWidget {
  const AiHubScreen({super.key});

  @override
  State<AiHubScreen> createState() => _AiHubScreenState();
}

class _Urgensi {
  final String label;
  final Color color;

  const _Urgensi(this.label, this.color);
}

class _AiHubScreenState extends State<AiHubScreen> {
  RingkasanLaporan? _ringkasan;
  bool _sudahDimuat = false;

  @override
  void initState() {
    super.initState();
    _muatRiwayat();
  }

  Future<void> _muatRiwayat() async {
    final hasil = await ZonaService.fetchRingkasan(hari: 30);
    if (!mounted) return;
    setState(() {
      _ringkasan = hasil;
      _sudahDimuat = true;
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
          title: Text(
            '🧠 Pusat AI Jaga Tani',
            style: GoogleFonts.spaceGrotesk(
              color: Colors.white,
              fontWeight: FontWeight.w800,
              fontSize: 18,
            ),
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.notifications_outlined, color: Colors.white),
              onPressed: () => context.push(AppConstants.routeNotifications),
            ),
          ],
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildHeroCard(),
              const SizedBox(height: 20),
              _buildSectionTitle('Fitur AI Utama'),
              const SizedBox(height: 12),
              _buildFeatureCard(
                context: context,
                emoji: '📡',
                title: 'Rekomendasi Sensor',
                description:
                    'Dapatkan saran tindakan langsung dari data sensor lahan Anda',
                tags: ['#Irigasi', '#Pupuk', '#Iklim'],
                buttonLabel: 'Analisis Sekarang',
                buttonColor: AppColors.accent,
                buttonTextColor: AppColors.textPrimary,
                cardColor: const Color(0xFFFFF9E6),
                route: '/ai/recommendation',
              ),
              const SizedBox(height: 16),
              _buildFeatureCard(
                context: context,
                emoji: '🔬',
                title: 'Diagnosa via Foto',
                description:
                    'Foto daun atau batang bermasalah, AI identifikasi penyakit & solusi',
                tags: ['#Penyakit', '#Hama', '#Nutrisi'],
                buttonLabel: 'Foto Sekarang',
                buttonColor: AppColors.primary,
                buttonTextColor: Colors.white,
                cardColor: const Color(0xFFE8F5E9),
                route: '/ai/diagnosa',
              ),
              const SizedBox(height: 16),
              _buildFeatureCard(
                context: context,
                emoji: '💬',
                title: 'Chatbot Pertanian',
                description:
                    'Tanya jawab seputar budidaya, irigasi, dan penyakit tanaman. Bisa kirim foto.',
                tags: ['#Tanya', '#Foto', '#Pertanian'],
                buttonLabel: 'Mulai Chat',
                buttonColor: AppColors.accent,
                buttonTextColor: AppColors.textPrimary,
                cardColor: const Color(0xFFFFF3E0),
                route: '/ai/chat',
              ),
              const SizedBox(height: 24),
              _buildSectionTitle('Aktivitas AI Terkini'),
              const SizedBox(height: 12),
              _buildRecentActivityList(),
              const SizedBox(height: 20),
              _buildTipsCard(),
              const SizedBox(height: 24),
            ],
          ),
        ),
        bottomNavigationBar: _buildBottomNav(context, 3),
      ),
    );
  }

  Widget _buildHeroCard() {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: const Color(0xFF3D1A6E),
        border: Border.all(color: Colors.black, width: 2),
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(
            color: Colors.black,
            offset: Offset(4, 4),
            blurRadius: 0,
          ),
        ],
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.accent,
                  border: Border.all(color: Colors.black, width: 1.5),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  '✨ POWERED BY AI',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: Colors.black,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            'AI Pertanian\nCerdas',
            style: GoogleFonts.spaceGrotesk(
              fontSize: 28,
              fontWeight: FontWeight.w900,
              color: Colors.white,
              height: 1.1,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Analisis otomatis berbasis data sensor real-time',
            style: GoogleFonts.spaceGrotesk(
              fontSize: 13,
              fontWeight: FontWeight.w400,
              color: Colors.white70,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionTitle(String title) {
    return Text(
      title,
      style: GoogleFonts.spaceGrotesk(
        fontSize: 18,
        fontWeight: FontWeight.w800,
        color: AppColors.textPrimary,
      ),
    );
  }

  Widget _buildFeatureCard({
    required BuildContext context,
    required String emoji,
    required String title,
    required String description,
    required List<String> tags,
    required String buttonLabel,
    required Color buttonColor,
    required Color buttonTextColor,
    required Color cardColor,
    required String route,
  }) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: cardColor,
        border: Border.all(color: Colors.black, width: 2),
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(
            color: Colors.black,
            offset: Offset(4, 4),
            blurRadius: 0,
          ),
        ],
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border.all(color: Colors.black, width: 2),
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black,
                      offset: Offset(3, 3),
                      blurRadius: 0,
                    ),
                  ],
                ),
                child: Center(
                  child: Text(emoji, style: const TextStyle(fontSize: 30)),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      description,
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 13,
                        fontWeight: FontWeight.w400,
                        color: AppColors.textSecondary,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: tags.map((tag) => _buildTagChip(tag)).toList(),
          ),
          const SizedBox(height: 16),
          GestureDetector(
            onTap: () => context.push(route),
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: buttonColor,
                border: Border.all(color: Colors.black, width: 2),
                borderRadius: BorderRadius.circular(10),
                boxShadow: const [
                  BoxShadow(
                    color: Colors.black,
                    offset: Offset(3, 3),
                    blurRadius: 0,
                  ),
                ],
              ),
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Center(
                child: Text(
                  buttonLabel,
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: buttonTextColor,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTagChip(String tag) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: Colors.black, width: 1.5),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        tag,
        style: GoogleFonts.spaceGrotesk(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: AppColors.textPrimary,
        ),
      ),
    );
  }

  Widget _buildRecentActivityList() {
    if (!_sudahDimuat) {
      return _buildPesanKotak('Memuat aktivitas...');
    }
    final ringkasan = _ringkasan;
    if (ringkasan == null) {
      return _buildPesanKotak('Server offline');
    }
    final riwayat = ringkasan.riwayat.take(3).toList();
    if (riwayat.isEmpty) {
      return _buildPesanKotak('Belum ada aktivitas');
    }

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: Colors.black, width: 2),
        borderRadius: BorderRadius.circular(14),
        boxShadow: const [
          BoxShadow(
            color: Colors.black,
            offset: Offset(4, 4),
            blurRadius: 0,
          ),
        ],
      ),
      child: Column(
        children: riwayat.asMap().entries.map((entry) {
          final isLast = entry.key == riwayat.length - 1;
          return Column(
            children: [
              _buildActivityRow(entry.value),
              if (!isLast)
                Divider(
                    height: 1,
                    thickness: 1,
                    color: Colors.black.withOpacity(0.1)),
            ],
          );
        }).toList(),
      ),
    );
  }

  Widget _buildPesanKotak(String pesan) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border.all(color: Colors.black, width: 2),
        borderRadius: BorderRadius.circular(14),
        boxShadow: const [
          BoxShadow(
            color: Colors.black,
            offset: Offset(4, 4),
            blurRadius: 0,
          ),
        ],
      ),
      child: Text(
        pesan,
        style: GoogleFonts.spaceGrotesk(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: AppColors.textSecondary,
        ),
      ),
    );
  }

  Widget _buildActivityRow(AksiLaporan aksi) {
    final urgensi = _urgensiDari(aksi.status);
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: urgensi.color.withOpacity(0.12),
              border: Border.all(color: urgensi.color, width: 1.5),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Center(
              child: Text(
                aksi.adalahPupuk ? '🌱' : '💧',
                style: const TextStyle(fontSize: 20),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _labelJenis(aksi.jenis),
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${_formatWaktu(aksi.waktu)} · ${_labelStatus(aksi.status)}',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 11,
                    fontWeight: FontWeight.w400,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: urgensi.color.withOpacity(0.15),
              border: Border.all(color: urgensi.color, width: 1.5),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              urgensi.label,
              style: GoogleFonts.spaceGrotesk(
                fontSize: 9,
                fontWeight: FontWeight.w800,
                color: urgensi.color,
              ),
            ),
          ),
        ],
      ),
    );
  }

  _Urgensi _urgensiDari(String status) {
    switch (status) {
      case 'dikirim':
        return _Urgensi('SEGERA', AppColors.danger);
      case 'ditolak_pengaman':
        return _Urgensi('PERHATIAN', AppColors.warning);
      case 'berhasil':
        return _Urgensi('AMAN', AppColors.success);
      default:
        return _Urgensi(
          status.isEmpty ? '-' : status.toUpperCase(),
          AppColors.textSecondary,
        );
    }
  }

  String _labelJenis(String jenis) {
    switch (jenis) {
      case 'pompa_irigasi':
        return 'Penyiraman';
      case 'pupuk':
        return 'Pemupukan';
      default:
        return jenis.isEmpty ? '-' : jenis;
    }
  }

  String _labelStatus(String status) {
    switch (status) {
      case 'berhasil':
        return 'Berhasil';
      case 'ditolak_pengaman':
        return 'Ditolak pengaman';
      case 'dikirim':
        return 'Dikirim';
      default:
        return status.isEmpty ? '-' : status;
    }
  }

  String _formatWaktu(String waktu) {
    if (waktu.isEmpty) return '-';
    final t = DateTime.tryParse(waktu);
    if (t == null) return waktu;
    final l = t.toLocal();
    String dua(int n) => n.toString().padLeft(2, '0');
    return '${dua(l.day)}/${dua(l.month)}/${l.year} ${dua(l.hour)}:${dua(l.minute)}';
  }

  Widget _buildTipsCard() {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFFE3F2FD),
        border: Border.all(color: const Color(0xFF1565C0), width: 2),
        borderRadius: BorderRadius.circular(14),
        boxShadow: const [
          BoxShadow(
            color: Colors.black,
            offset: Offset(4, 4),
            blurRadius: 0,
          ),
        ],
      ),
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('💡', style: TextStyle(fontSize: 24)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Tahukah Anda?',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: const Color(0xFF1565C0),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Model AI hanya membantu pemeriksaan awal. Untuk keputusan penanganan, konsultasikan dengan penyuluh.',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 12,
                    fontWeight: FontWeight.w400,
                    color: const Color(0xFF1565C0),
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ],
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
