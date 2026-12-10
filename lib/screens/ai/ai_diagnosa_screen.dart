import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:jaga_tani/core/theme/app_colors.dart';
import 'package:jaga_tani/data/services/plant_diagnosis_service.dart';

class AiDiagnosaScreen extends StatefulWidget {
  const AiDiagnosaScreen({super.key});
  @override
  State<AiDiagnosaScreen> createState() => _AiDiagnosaScreenState();
}

class _AiDiagnosaScreenState extends State<AiDiagnosaScreen>
    with TickerProviderStateMixin {
  final ImagePicker _picker = ImagePicker();
  final PlantDiagnosisService _diagnosisService = PlantDiagnosisService();

  File? _selectedImage;
  bool _isAnalyzing = false;
  bool _isSaved = false;
  DiagnosisResult? _result;
  String _analyzeText = 'Memulai analisis...';

  Timer? _timer;
  late AnimationController _spinController;
  late AnimationController _confController;
  late Animation<double> _confAnim;

  final List<String> _analyzeSteps = const [
    'Membaca gambar daun (224x224)...',
    'Mengekstrak pola visual penyakit...',
    'Menjalankan inferensi on-device...',
    'Menyusun rekomendasi agronomi...',
  ];

  @override
  void initState() {
    super.initState();
    _diagnosisService.initialize();

    _spinController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 1),
    );

    _confController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    );
    _confAnim = Tween<double>(begin: 0, end: 0).animate(_confController);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _spinController.dispose();
    _confController.dispose();
    super.dispose();
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final XFile? picked = await _picker.pickImage(
        source: source,
        maxWidth: 1024,
        maxHeight: 1024,
        imageQuality: 85,
      );
      if (picked == null) return;
      setState(() {
        _selectedImage = File(picked.path);
        _result = null;
        _isSaved = false;
      });
      _confController.reset();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Gagal membuka ${source == ImageSource.camera ? 'kamera' : 'galeri'}: $e',
            style: GoogleFonts.spaceGrotesk(fontWeight: FontWeight.w700),
          ),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  Future<void> _startAnalysis() async {
    if (_selectedImage == null) return;

    _spinController.repeat();
    setState(() {
      _isAnalyzing = true;
      _result = null;
      _isSaved = false;
      _analyzeText = _analyzeSteps[0];
    });

    int step = 1;
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(milliseconds: 450), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (step < _analyzeSteps.length) {
        setState(() => _analyzeText = _analyzeSteps[step]);
        step++;
      }
    });

    try {
      final diagnosis = await _diagnosisService.analyzeImage(
        imageFile: _selectedImage!,
      );

      await Future.delayed(const Duration(milliseconds: 800));
      _timer?.cancel();
      _spinController.stop();

      // Otomatis simpan ke riwayat beserta metadata lengkap
      await _diagnosisService.saveDiagnosisToHistory(diagnosis);

      if (!mounted) return;
      _confAnim = Tween<double>(
        begin: 0,
        end: diagnosis.confidence,
      ).animate(CurvedAnimation(parent: _confController, curve: Curves.easeOut));

      setState(() {
        _isAnalyzing = false;
        _result = diagnosis;
        _isSaved = true;
      });
      _confController.forward(from: 0);
    } catch (e) {
      _timer?.cancel();
      _spinController.stop();
      if (!mounted) return;
      setState(() => _isAnalyzing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Gagal menganalisis gambar: $e',
            style: GoogleFonts.spaceGrotesk(fontWeight: FontWeight.w700),
          ),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  Future<void> _saveResult() async {
    if (_result == null) return;
    if (!_isSaved) {
      await _diagnosisService.saveDiagnosisToHistory(_result!);
      if (!mounted) return;
      setState(() => _isSaved = true);
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Hasil diagnosa & metadata tersimpan di Riwayat! 💾',
          style: GoogleFonts.spaceGrotesk(fontWeight: FontWeight.w700),
        ),
        backgroundColor: AppColors.primary,
      ),
    );
  }

  void _reset() {
    _timer?.cancel();
    _spinController.stop();
    setState(() {
      _selectedImage = null;
      _isAnalyzing = false;
      _result = null;
      _isSaved = false;
    });
    _confController.reset();
  }

  Future<void> _showHistorySheet() async {
    final history = await _diagnosisService.loadHistory();
    if (!mounted) return;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) => Container(
          height: MediaQuery.of(context).size.height * 0.78,
          decoration: const BoxDecoration(
            color: AppColors.background,
            border: Border(top: BorderSide(color: Colors.black, width: 2.5)),
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '📜 Riwayat Diagnosa AI',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                  if (history.isNotEmpty)
                    TextButton(
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () async {
                        await _diagnosisService.clearHistory();
                        setModalState(() => history.clear());
                      },
                      child: Text(
                        'Hapus Semua',
                        style: GoogleFonts.spaceGrotesk(
                          color: AppColors.danger,
                          fontWeight: FontWeight.w700,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  const SizedBox(width: 6),
                  GestureDetector(
                    onTap: () => Navigator.pop(ctx),
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        border: Border.all(color: Colors.black, width: 1.8),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(Icons.close, size: 18, color: Colors.black),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (history.isEmpty)
                Expanded(
                  child: Center(
                    child: Text(
                      'Belum ada riwayat diagnosa yang tersimpan.',
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 13,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                )
              else
                Expanded(
                  child: ListView.builder(
                    itemCount: history.length,
                    itemBuilder: (_, i) {
                      final item = history[i];
                      final dt = DateTime.tryParse(item['timestamp'] ?? '');
                      final dateStr = dt != null
                          ? DateFormat('dd MMM yyyy, HH:mm').format(dt)
                          : '-';
                      final confPct = (((item['confidence'] as num?) ?? 0) * 100).round();
                      final imgPath = item['imagePath'] as String?;
                      final hasFile = imgPath != null && File(imgPath).existsSync();
                      final w = item['imageWidth'];
                      final h = item['imageHeight'];
                      final sizeKb = item['fileSizeKb'];
                      final engine = item['engine'] ?? 'On-Device';

                      return Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          boxShadow: const [
                            BoxShadow(color: Colors.black, offset: Offset(3, 3), blurRadius: 0),
                          ],
                        ),
                        child: Material(
                          color: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: const BorderSide(color: Colors.black, width: 2),
                          ),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () {
                              Navigator.pop(ctx);
                              _openHistoryDetail(item);
                            },
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      if (hasFile)
                                        ClipRRect(
                                          borderRadius: BorderRadius.circular(8),
                                          child: Image.file(
                                            File(imgPath),
                                            width: 48,
                                            height: 48,
                                            fit: BoxFit.cover,
                                          ),
                                        )
                                      else
                                        Container(
                                          width: 48,
                                          height: 48,
                                          decoration: BoxDecoration(
                                            color: AppColors.background,
                                            borderRadius: BorderRadius.circular(8),
                                            border: Border.all(color: Colors.black26),
                                          ),
                                          child: Center(
                                            child: Text(
                                              item['emoji'] ?? '🌿',
                                              style: const TextStyle(fontSize: 24),
                                            ),
                                          ),
                                        ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              item['title'] ?? '-',
                                              style: GoogleFonts.spaceGrotesk(
                                                fontSize: 13.5,
                                                fontWeight: FontWeight.w800,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              '${item['cropSelected']} • ${item['severity'] ?? '-'}',
                                              style: GoogleFonts.spaceGrotesk(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w600,
                                                color: AppColors.primary,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                        decoration: BoxDecoration(
                                          color: AppColors.accent,
                                          border: Border.all(color: Colors.black, width: 1.5),
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          '$confPct%',
                                          style: GoogleFonts.spaceGrotesk(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w900,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const Divider(height: 16, color: Colors.black12),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Expanded(
                                        child: Text(
                                          '🕒 $dateStr  •  ⚙️ $engine',
                                          style: GoogleFonts.spaceGrotesk(
                                            fontSize: 10.5,
                                            color: AppColors.textSecondary,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                      Text(
                                        'Lihat Detail →',
                                        style: GoogleFonts.spaceGrotesk(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w800,
                                          color: AppColors.primary,
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (w != null && h != null)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 2),
                                      child: Text(
                                        '🖼️ Resolusi: ${w}x$h px  •  Ukuran: ${sizeKb ?? '-'} KB',
                                        style: GoogleFonts.spaceGrotesk(
                                          fontSize: 10.5,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _openHistoryDetail(Map<String, dynamic> item) {
    final diseaseId = item['diseaseId'] as String? ?? '';
    final disease = PlantDiagnosisService.getDiseaseInfo(diseaseId) ??
        DiseaseInfo(
          id: diseaseId,
          crop: item['cropSelected'] as String? ?? 'Padi / Jagung / Cabai',
          title: item['title'] as String? ?? 'Hasil Diagnosa',
          scientificName: item['scientificName'] as String? ?? '-',
          severity: item['severity'] as String? ?? '-',
          emoji: item['emoji'] as String? ?? '🌿',
          symptoms: const ['Data gejala lengkap tidak tersedia untuk entri lama.'],
          cause: 'Riwayat tersimpan dari pemindaian sebelumnya.',
          solutions: const ['Lakukan pemindaian ulang jika membutuhkan rekomendasi terbaru.'],
          products: const [],
        );

    final imgPath = item['imagePath'] as String?;
    final hasFile = imgPath != null && File(imgPath).existsSync();
    final conf = ((item['confidence'] as num?) ?? 0.0).toDouble();
    final usedTflite = item['usedTfliteModel'] as bool? ?? false;
    final dt = DateTime.tryParse(item['timestamp'] ?? '') ?? DateTime.now();
    final w = (item['imageWidth'] as num?)?.toInt() ?? 0;
    final h = (item['imageHeight'] as num?)?.toInt() ?? 0;
    final sizeKb = double.tryParse('${item['fileSizeKb'] ?? 0}') ?? 0.0;

    final restoredResult = DiagnosisResult(
      disease: disease,
      confidence: conf,
      usedTfliteModel: usedTflite,
      isUncertain: conf < 0.60,
      cropSelected: item['cropSelected'] as String? ?? disease.crop,
      zoneSelected: item['zoneSelected'] as String? ?? 'Lahan Terpantau',
      imagePath: imgPath ?? '',
      imageWidth: w,
      imageHeight: h,
      fileSizeBytes: (sizeKb * 1024).round(),
      timestamp: dt,
    );

    _confAnim = Tween<double>(begin: 0, end: conf)
        .animate(CurvedAnimation(parent: _confController, curve: Curves.easeOut));

    setState(() {
      _selectedImage = hasFile ? File(imgPath) : null;
      _isAnalyzing = false;
      _result = restoredResult;
      _isSaved = true;
    });
    _confController.forward(from: 0);
  }

  Widget _buildNeuActionButton({
    required String label,
    required Color bg,
    required Color textColor,
    required VoidCallback onTap,
  }) {
    return Container(
      height: 52,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        boxShadow: const [
          BoxShadow(color: Colors.black, offset: Offset(3, 3), blurRadius: 0),
        ],
      ),
      child: ElevatedButton(
        onPressed: onTap,
        style: ElevatedButton.styleFrom(
          backgroundColor: bg,
          foregroundColor: textColor,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: const BorderSide(color: Colors.black, width: 2),
          ),
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: GoogleFonts.spaceGrotesk(
            fontSize: 14,
            fontWeight: FontWeight.w800,
            color: textColor,
          ),
        ),
      ),
    );
  }

  Widget _buildSupportedCropsInfoCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFE8F5E9),
        border: Border.all(color: Colors.black, width: 2),
        borderRadius: BorderRadius.circular(12),
        boxShadow: const [
          BoxShadow(color: Colors.black, offset: Offset(3, 3), blurRadius: 0),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('ℹ️', style: TextStyle(fontSize: 18)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Cakupan Tanaman yang Didukung',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: AppColors.primary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Saat ini diagnosa foto AI hanya mendukung identifikasi penyakit dan hara untuk tanaman Padi 🌾, Jagung 🌽, dan Cabai 🌶️.',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 12,
                    color: AppColors.textPrimary,
                    height: 1.4,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool hasPhoto = _selectedImage != null;
    final bool hasResult = _result != null;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (context.canPop()) {
          context.pop();
        } else {
          context.go('/ai');
        }
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.primary,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white, size: 20),
            onPressed: () {
              if (context.canPop()) {
                context.pop();
              } else {
                context.go('/ai');
              }
            },
          ),
          title: Text(
            '🔬 Diagnosa Tanaman AI',
            style: GoogleFonts.spaceGrotesk(
              color: Colors.white,
              fontWeight: FontWeight.w800,
              fontSize: 18,
            ),
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.history_rounded, color: Colors.white),
              tooltip: 'Riwayat Diagnosa',
              onPressed: _showHistorySheet,
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 36),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // State 1: Belum ada foto
                if (!hasPhoto && !_isAnalyzing && !hasResult) ...[
                  _buildSupportedCropsInfoCard(),
                  const SizedBox(height: 16),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF8E1),
                      border: Border.all(color: Colors.black, width: 2),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '📷 Cara foto yang benar: ambil satu helai daun yang jelas, memenuhi frame, dengan cahaya terang dan tanpa layar HP. Foto selain daun (tanah, tangan, benda lain) dapat menghasilkan diagnosa yang salah. Model hanya dilatih untuk padi, jagung, dan cabai.',
                      style: GoogleFonts.spaceGrotesk(fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      border: Border.all(color: Colors.black, width: 2),
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: const [
                        BoxShadow(color: Colors.black, offset: Offset(4, 4), blurRadius: 0),
                      ],
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 68,
                          height: 68,
                          decoration: BoxDecoration(
                            color: const Color(0xFFF5F5F0),
                            border: Border.all(color: Colors.black, width: 2),
                            borderRadius: BorderRadius.circular(16),
                            boxShadow: const [
                              BoxShadow(color: Colors.black, offset: Offset(3, 3), blurRadius: 0),
                            ],
                          ),
                          child: const Center(
                            child: Text('📷', style: TextStyle(fontSize: 34)),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          'Foto Daun Tanaman Bermasalah',
                          textAlign: TextAlign.center,
                          style: GoogleFonts.spaceGrotesk(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Pilih tombol Kamera atau Galeri di bawah untuk memulai diagnosa (Offline On-Device AI)',
                          textAlign: TextAlign.center,
                          style: GoogleFonts.spaceGrotesk(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: _buildNeuActionButton(
                          label: '📷 Kamera',
                          bg: AppColors.primary,
                          textColor: Colors.white,
                          onTap: () => _pickImage(ImageSource.camera),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _buildNeuActionButton(
                          label: '🖼️ Galeri',
                          bg: Colors.white,
                          textColor: AppColors.textPrimary,
                          onTap: () => _pickImage(ImageSource.gallery),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Container(
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF9E6),
                      border: Border.all(color: Colors.black, width: 2),
                      borderRadius: BorderRadius.circular(12),
                      boxShadow: const [
                        BoxShadow(color: Colors.black, offset: Offset(3, 3), blurRadius: 0),
                      ],
                    ),
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '💡 Tips Foto yang Akurat',
                          style: GoogleFonts.spaceGrotesk(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 8),
                        ...[
                          'Ambil dari jarak 20–30 cm agar bercak daun terlihat jelas',
                          'Pastikan pencahayaan cukup (tidak terlalu gelap / silau)',
                          'Fokus pada daun yang paling menunjukkan gejala penyakit',
                          'Hanya gunakan untuk daun tanaman Padi, Jagung, atau Cabai',
                        ].map(
                          (tip) => Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('• ', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
                                Expanded(
                                  child: Text(
                                    tip,
                                    style: GoogleFonts.spaceGrotesk(
                                      fontSize: 12,
                                      color: AppColors.textSecondary,
                                      height: 1.35,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                // State 2: Foto siap dianalisis (tampil di tengah)
                if (hasPhoto && !_isAnalyzing && !hasResult) ...[
                  _buildSupportedCropsInfoCard(),
                  const SizedBox(height: 16),
                  Center(
                    child: Container(
                      width: double.infinity,
                      height: 260,
                      decoration: BoxDecoration(
                        color: Colors.black,
                        border: Border.all(color: Colors.black, width: 2.5),
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: const [
                          BoxShadow(color: Colors.black, offset: Offset(4, 4), blurRadius: 0),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(13.5),
                        child: Center(
                          child: Image.file(
                            _selectedImage!,
                            fit: BoxFit.contain,
                            width: double.infinity,
                            height: double.infinity,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: _buildNeuActionButton(
                          label: '↩ Ganti Foto',
                          bg: Colors.white,
                          textColor: Colors.black,
                          onTap: _reset,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 2,
                        child: _buildNeuActionButton(
                          label: '🧠 Analisis Sekarang',
                          bg: AppColors.accent,
                          textColor: Colors.black,
                          onTap: _startAnalysis,
                        ),
                      ),
                    ],
                  ),
                ],

                // State 3: Sedang menganalisis
                if (_isAnalyzing) ...[
                  const SizedBox(height: 48),
                  Center(
                    child: RotationTransition(
                      turns: _spinController,
                      child: Container(
                        width: 80,
                        height: 80,
                        decoration: BoxDecoration(
                          color: AppColors.primary,
                          border: Border.all(color: Colors.black, width: 2),
                          borderRadius: BorderRadius.circular(20),
                          boxShadow: const [
                            BoxShadow(color: Colors.black, offset: Offset(4, 4), blurRadius: 0),
                          ],
                        ),
                        child: const Center(
                          child: Text('🧠', style: TextStyle(fontSize: 36)),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    'AI Sedang Menganalisis...',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 20,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _analyzeText,
                    textAlign: TextAlign.center,
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 14,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 24),
                  Container(
                    width: double.infinity,
                    height: 8,
                    decoration: BoxDecoration(
                      color: Colors.black12,
                      border: Border.all(color: Colors.black, width: 1.5),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: LinearProgressIndicator(
                      backgroundColor: Colors.transparent,
                      color: AppColors.primary,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ],

                // State 4: Hasil Diagnosa
                if (hasResult) _buildResultView(_result!),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildResultView(DiagnosisResult res) {
    final disease = res.disease;
    final confPct = (res.confidence * 100).round();
    final Color headerColor = res.isUncertain
        ? const Color(0xFF8D4004)
        : (disease.severity == 'Sehat' ? AppColors.primary : const Color(0xFF1A4D2E));

    return Column(
      children: [
        if (_selectedImage != null) ...[
          Center(
            child: Container(
              width: double.infinity,
              height: 190,
              decoration: BoxDecoration(
                color: Colors.black,
                border: Border.all(color: Colors.black, width: 2),
                borderRadius: BorderRadius.circular(12),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Center(
                  child: Image.file(
                    _selectedImage!,
                    fit: BoxFit.contain,
                    width: double.infinity,
                    height: double.infinity,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
        ],

        Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: headerColor,
            border: Border.all(color: Colors.black, width: 2),
            borderRadius: BorderRadius.circular(14),
            boxShadow: const [
              BoxShadow(color: Colors.black, offset: Offset(4, 4), blurRadius: 0),
            ],
          ),
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(disease.emoji, style: const TextStyle(fontSize: 22)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      res.cropSelected,
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppColors.accent,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: Colors.black, width: 1.5),
                    ),
                    child: Text(
                      '$confPct% Yakin',
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: Colors.black,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                disease.title,
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 21,
                  fontWeight: FontWeight.w900,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${disease.scientificName} • Keparahan: ${disease.severity}',
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 12,
                  color: Colors.white70,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Text(
                    'Keyakinan:',
                    style: GoogleFonts.spaceGrotesk(fontSize: 12, color: Colors.white70),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: AnimatedBuilder(
                      animation: _confAnim,
                      builder: (c, _) => Container(
                        height: 10,
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.white30, width: 1),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: LinearProgressIndicator(
                          value: _confAnim.value,
                          backgroundColor: Colors.white12,
                          color: AppColors.accent,
                          borderRadius: BorderRadius.circular(5),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '$confPct%',
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: AppColors.accent,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.25),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  res.usedTfliteModel
                      ? '⚡ Engine: Model TFLite On-Device (${res.imageWidth}x${res.imageHeight} px)'
                      : '🎨 Engine: Analisis Visual Daun Lokal (${res.imageWidth}x${res.imageHeight} px)',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 10.5,
                    color: Colors.white70,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        if (res.isUncertain)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 14),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFFEBEE),
              border: Border.all(color: AppColors.danger, width: 2),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              '⚠️ Keyakinan model belum cukup tinggi. Ambil ulang foto daun langsung (bukan foto layar) dengan pencahayaan terang atau cek kandidat lain di bawah.',
              style: GoogleFonts.spaceGrotesk(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppColors.danger,
              ),
            ),
          ),

        Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.all(12),
          child: Text(
            'Hasil ini dari model di perangkat dan hanya membantu pemeriksaan awal. Model hanya dilatih untuk daun padi, jagung, dan cabai, serta belum diuji di lapangan. Untuk keputusan penanganan, konsultasikan dengan penyuluh atau ahli pertanian.',
            style: GoogleFonts.spaceGrotesk(fontSize: 11, color: Colors.black54),
          ),
        ),

        if (res.topCandidates.length > 1)
          _buildResultSection(
            '📊 Kandidat Prediksi Lainnya (Top-3)',
            Colors.white,
            child: Column(
              children: res.topCandidates.asMap().entries.map((entry) {
                final idx = entry.key;
                final cand = entry.value;
                final pct = (cand.confidence * 100).round();
                return Container(
                  margin: EdgeInsets.only(
                    bottom: idx == res.topCandidates.length - 1 ? 0 : 8,
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: idx == 0 ? const Color(0xFFE8F5E9) : AppColors.background,
                    border: Border.all(
                      color: idx == 0 ? AppColors.primary : Colors.black26,
                      width: idx == 0 ? 1.5 : 1,
                    ),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Text(
                        '${idx + 1}. ${cand.disease.emoji}',
                        style: const TextStyle(fontSize: 14),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${cand.disease.crop} — ${cand.disease.title}',
                          style: GoogleFonts.spaceGrotesk(
                            fontSize: 12,
                            fontWeight: idx == 0 ? FontWeight.w800 : FontWeight.w600,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: idx == 0 ? AppColors.accent : Colors.white,
                          border: Border.all(color: Colors.black, width: 1),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '$pct%',
                          style: GoogleFonts.spaceGrotesk(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
          ),

        _buildResultSection(
          '🔍 Gejala yang Terdeteksi',
          Colors.white,
          child: Column(
            children: disease.symptoms
                .map(
                  (g) => Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          margin: const EdgeInsets.only(top: 5, right: 8),
                          width: 6,
                          height: 6,
                          decoration: const BoxDecoration(
                            color: AppColors.danger,
                            shape: BoxShape.circle,
                          ),
                        ),
                        Expanded(
                          child: Text(
                            g,
                            style: GoogleFonts.spaceGrotesk(
                              fontSize: 13,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
                .toList(),
          ),
        ),

        _buildResultSection(
          '🧪 Penyebab',
          Colors.white,
          child: Text(
            disease.cause,
            style: GoogleFonts.spaceGrotesk(
              fontSize: 13,
              color: AppColors.textSecondary,
              height: 1.5,
            ),
          ),
        ),

        Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 14),
          decoration: BoxDecoration(
            color: AppColors.accent,
            border: Border.all(color: Colors.black, width: 2),
            borderRadius: BorderRadius.circular(14),
            boxShadow: const [
              BoxShadow(color: Colors.black, offset: Offset(4, 4), blurRadius: 0),
            ],
          ),
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '💊 Solusi Rekomendasi',
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 14,
                  fontWeight: FontWeight.w900,
                  color: Colors.black,
                ),
              ),
              const SizedBox(height: 12),
              ...disease.solutions.asMap().entries.map(
                    (e) => Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 20,
                            height: 20,
                            margin: const EdgeInsets.only(right: 10, top: 1),
                            decoration: BoxDecoration(
                              color: Colors.black,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Center(
                              child: Text(
                                '${e.key + 1}',
                                style: GoogleFonts.spaceGrotesk(
                                  fontSize: 11,
                                  color: AppColors.accent,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              e.value,
                              style: GoogleFonts.spaceGrotesk(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: Colors.black,
                                height: 1.4,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
            ],
          ),
        ),

        if (disease.products.isNotEmpty)
          _buildResultSection(
            '🛒 Produk / Penanganan Disarankan',
            Colors.white,
            child: Column(
              children: disease.products
                  .map((p) => _buildProductRow(p.name, p.dose, p.isPrimary))
                  .toList(),
            ),
          ),

        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _buildNeuActionButton(
                label: '🔄 Foto Ulang',
                bg: Colors.white,
                textColor: Colors.black,
                onTap: _reset,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _buildNeuActionButton(
                label: _isSaved ? '✅ Tersimpan' : '💾 Simpan Hasil',
                bg: _isSaved ? AppColors.success : AppColors.primary,
                textColor: Colors.white,
                onTap: _saveResult,
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _buildResultSection(String title, Color bg, {required Widget child}) =>
      Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 14),
        decoration: BoxDecoration(
          color: bg,
          border: Border.all(color: Colors.black, width: 2),
          borderRadius: BorderRadius.circular(12),
          boxShadow: const [
            BoxShadow(color: Colors.black, offset: Offset(3, 3), blurRadius: 0),
          ],
        ),
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: GoogleFonts.spaceGrotesk(fontSize: 14, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 10),
            child,
          ],
        ),
      );

  Widget _buildProductRow(String name, String dose, bool isPrimary) => Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: isPrimary ? const Color(0xFFFFFEF2) : Colors.white,
          border: Border.all(
            color: isPrimary ? Colors.black : Colors.black26,
            width: 1.5,
          ),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Text(isPrimary ? '⭐' : '○', style: const TextStyle(fontSize: 14)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                name,
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 13,
                  fontWeight: isPrimary ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: AppColors.success.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                dose,
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: AppColors.success,
                ),
              ),
            ),
          ],
        ),
      );
}