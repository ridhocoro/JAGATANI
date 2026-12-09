import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tflite_flutter/tflite_flutter.dart';

class DiseaseProduct {
  final String name;
  final String dose;
  final bool isPrimary;

  const DiseaseProduct({
    required this.name,
    required this.dose,
    this.isPrimary = false,
  });
}

class DiseaseInfo {
  final String id;
  final String crop; // 'Padi', 'Jagung', 'Cabai'
  final String title;
  final String scientificName;
  final String severity; // 'Sehat', 'Sedang', 'Tinggi', 'Tidak Dikenali'
  final String emoji;
  final List<String> symptoms;
  final String cause;
  final List<String> solutions;
  final List<DiseaseProduct> products;

  const DiseaseInfo({
    required this.id,
    required this.crop,
    required this.title,
    required this.scientificName,
    required this.severity,
    required this.emoji,
    required this.symptoms,
    required this.cause,
    required this.solutions,
    required this.products,
  });
}

class DiagnosisCandidate {
  final DiseaseInfo disease;
  final double confidence;

  const DiagnosisCandidate({
    required this.disease,
    required this.confidence,
  });
}

class DiagnosisResult {
  final DiseaseInfo disease;
  final double confidence; // 0.0 - 1.0
  final bool usedTfliteModel;
  final bool isUncertain;
  final String cropSelected;
  final String zoneSelected;
  final String imagePath;
  final int imageWidth;
  final int imageHeight;
  final int fileSizeBytes;
  final DateTime timestamp;
  final List<DiagnosisCandidate> topCandidates;

  DiagnosisResult({
    required this.disease,
    required this.confidence,
    required this.usedTfliteModel,
    required this.isUncertain,
    required this.cropSelected,
    required this.zoneSelected,
    required this.imagePath,
    required this.imageWidth,
    required this.imageHeight,
    required this.fileSizeBytes,
    required this.timestamp,
    this.topCandidates = const [],
  });

  Map<String, dynamic> toJson() => {
        'diseaseId': disease.id,
        'title': disease.title,
        'scientificName': disease.scientificName,
        'severity': disease.severity,
        'emoji': disease.emoji,
        'confidence': confidence,
        'usedTfliteModel': usedTfliteModel,
        'engine': usedTfliteModel ? 'TFLite On-Device' : 'Analisis Visual Lokal',
        'cropSelected': cropSelected,
        'zoneSelected': zoneSelected,
        'imagePath': imagePath,
        'imageWidth': imageWidth,
        'imageHeight': imageHeight,
        'fileSizeKb': (fileSizeBytes / 1024).toStringAsFixed(1),
        'timestamp': timestamp.toIso8601String(),
      };
}

class PlantDiagnosisService {
  static final PlantDiagnosisService _instance = PlantDiagnosisService._internal();
  factory PlantDiagnosisService() => _instance;
  PlantDiagnosisService._internal();

  static const String _modelAssetPath = 'assets/models/plant_disease.tflite';
  static const String _labelsAssetPath = 'assets/models/labels.txt';
  static const String _historyPrefsKey = 'jagatani_diagnosis_history';
  static const int _inputSize = 224;

  Interpreter? _interpreter;
  List<String> _labels = [];
  bool _initialized = false;

  bool get isTfliteReady => _interpreter != null && _labels.isNotEmpty;

  /// Muat model TFLite (.tflite) dan labels.txt dari assets jika tersedia.
  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;

    try {
      final rawLabels = await rootBundle.loadString(_labelsAssetPath);
      _labels = rawLabels
          .split('\n')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
    } catch (e) {
      debugPrint('[PlantDiagnosis] Gagal memuat labels.txt: $e');
      _labels = _diseaseDb.keys.toList();
    }

    try {
      await rootBundle.load(_modelAssetPath);
      _interpreter = await Interpreter.fromAsset(_modelAssetPath);
      debugPrint('[PlantDiagnosis] Model TFLite berhasil dimuat ($_modelAssetPath).');
    } catch (e) {
      _interpreter = null;
      debugPrint(
        '[PlantDiagnosis] File $_modelAssetPath belum tersedia ($e). '
        'Menggunakan mode analisis warna daun lokal.',
      );
    }
  }

  /// Jalankan diagnosa pada foto daun tanaman secara on-device.
  Future<DiagnosisResult> analyzeImage({
    required File imageFile,
    String crop = 'Padi / Jagung / Cabai',
    String zone = 'Lahan Terpantau',
  }) async {
    await initialize();

    final bytes = await imageFile.readAsBytes();
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      throw Exception('Gagal membaca file gambar.');
    }

    // Resize langsung gambar RGB ke 224x224 agar konsisten dengan pipeline evaluasi Colab
    final resized = img.copyResize(decoded, width: _inputSize, height: _inputSize);

    if (_interpreter != null && _labels.isNotEmpty) {
      return _runTfliteInference(
        resized: resized,
        imagePath: imageFile.path,
        imageWidth: decoded.width,
        imageHeight: decoded.height,
        fileSizeBytes: bytes.length,
        zone: zone,
      );
    }

    return _runColorHeuristicFallback(
      resized: resized,
      imagePath: imageFile.path,
      imageWidth: decoded.width,
      imageHeight: decoded.height,
      fileSizeBytes: bytes.length,
      crop: crop,
      zone: zone,
    );
  }

  DiagnosisResult _runTfliteInference({
    required img.Image resized,
    required String imagePath,
    required int imageWidth,
    required int imageHeight,
    required int fileSizeBytes,
    required String zone,
  }) {
    // Bentuk tensor input [1, 224, 224, 3] RGB rentang [0, 255]
    // (sesuai built-in preprocessing MobileNetV3Small Keras/TFLite)
    final input = List.generate(
      1,
      (_) => List.generate(
        _inputSize,
        (y) => List.generate(_inputSize, (x) {
          final pixel = resized.getPixel(x, y);
          return [
            pixel.r.toDouble(),
            pixel.g.toDouble(),
            pixel.b.toDouble(),
          ];
        }),
      ),
    );

    final outputShape = _interpreter!.getOutputTensor(0).shape;
    final numClasses = outputShape.last;
    final output = List.generate(1, (_) => List.filled(numClasses, 0.0));

    _interpreter!.run(input, output);

    final scores = output[0];
    final indexed = <MapEntry<int, double>>[];
    for (int i = 0; i < scores.length && i < _labels.length; i++) {
      indexed.add(MapEntry(i, (scores[i] as num).toDouble()));
    }
    indexed.sort((a, b) => b.value.compareTo(a.value));

    final bestIdx = indexed.isNotEmpty ? indexed.first.key : 0;
    final bestScore = indexed.isNotEmpty ? indexed.first.value : 0.0;

    final label = _labels[bestIdx];
    final disease = _diseaseDb[label] ?? _diseaseDb['Padi__normal']!;
    final conf = bestScore.clamp(0.0, 0.99);

    final topCandidates = indexed
        .where((e) => e.value >= 0.05 || e.key == bestIdx)
        .take(3)
        .map((e) {
          final l = _labels[e.key];
          final d = _diseaseDb[l] ?? _diseaseDb['Padi__normal']!;
          return DiagnosisCandidate(disease: d, confidence: e.value.clamp(0.0, 0.99));
        })
        .toList();

    return DiagnosisResult(
      disease: disease,
      confidence: conf,
      usedTfliteModel: true,
      isUncertain: conf < 0.75,
      cropSelected: disease.crop,
      zoneSelected: zone,
      imagePath: imagePath,
      imageWidth: imageWidth,
      imageHeight: imageHeight,
      fileSizeBytes: fileSizeBytes,
      timestamp: DateTime.now(),
      topCandidates: topCandidates,
    );
  }

  /// Analisis HSV, deteksi bintik/halo (Frog-Eye / Cercospora), dan embun tepung
  /// terfokus di area tengah daun sebagai fallback ringan saat .tflite belum dipasang.
  DiagnosisResult _runColorHeuristicFallback({
    required img.Image resized,
    required String imagePath,
    required int imageWidth,
    required int imageHeight,
    required int fileSizeBytes,
    required String crop,
    required String zone,
  }) {
    // Klasifikasi tiap piksel pada grid 224x224:
    // 0 = latar/lainnya, 1 = hijau sehat, 2 = kuning klorosis/halo,
    // 3 = coklat/gelap bercak (lesion), 4 = putih/kelabu (pusat bercak / embun tepung)
    const int gridSize = _inputSize ~/ 2; // 112x112
    final List<int> grid = List.filled(gridSize * gridSize, 0);

    double totalWeight = 0;
    double greenHealthy = 0;
    double yellowChlorosis = 0;
    double darkBrownSpot = 0;
    double whiteGray = 0;

    final int marginMin = (gridSize * 0.15).round();
    final int marginMax = (gridSize * 0.85).round();

    for (int gy = 0; gy < gridSize; gy++) {
      for (int gx = 0; gx < gridSize; gx++) {
        final p = resized.getPixel(gx * 2, gy * 2);
        final r = p.r.toDouble() / 255.0;
        final g = p.g.toDouble() / 255.0;
        final b = p.b.toDouble() / 255.0;

        final maxC = math.max(r, math.max(g, b));
        final minC = math.min(r, math.min(g, b));
        final delta = maxC - minC;

        double hue = 0.0;
        if (delta > 1e-5) {
          if (maxC == r) {
            hue = 60.0 * (((g - b) / delta) % 6);
          } else if (maxC == g) {
            hue = 60.0 * (((b - r) / delta) + 2);
          } else {
            hue = 60.0 * (((r - g) / delta) + 4);
          }
          if (hue < 0) hue += 360.0;
        }
        final sat = maxC > 1e-5 ? delta / maxC : 0.0;
        final val = maxC;

        final bool inCenter =
            gx >= marginMin && gx <= marginMax && gy >= marginMin && gy <= marginMax;
        final double w = inCenter ? 2.0 : 0.75;
        totalWeight += w;

        int cls = 0;
        if (hue >= 68 && hue <= 165 && sat >= 0.20 && val >= 0.14) {
          cls = 1; // Hijau sehat
          greenHealthy += w;
        } else if (hue >= 36 && hue < 68 && sat >= 0.22 && val >= 0.25) {
          cls = 2; // Kuning klorosis / halo
          yellowChlorosis += w;
        } else if ((hue >= 4 && hue < 36 && sat >= 0.18 && val >= 0.08 && val <= 0.68) ||
            (val >= 0.05 && val <= 0.28 && sat <= 0.45)) {
          cls = 3; // Bintik coklat tua / hitam (lesion)
          darkBrownSpot += w;
        } else if (sat <= 0.22 && val >= 0.48 && val <= 0.95) {
          cls = 4; // Putih / abu-abu (pusat frog-eye / embun tepung)
          whiteGray += w;
        }
        grid[gy * gridSize + gx] = cls;
      }
    }

    // Hitung kepadatan bintik kecil (spot/halo transitions):
    // Piksel coklat/gelap (3) atau abu-abu (4) yang bertetangga dekat dengan daun kuning/hijau (1/2)
    int spotEdges = 0;
    int leafGridCount = 0;
    for (int gy = 2; gy < gridSize - 2; gy++) {
      for (int gx = 2; gx < gridSize - 2; gx++) {
        final c = grid[gy * gridSize + gx];
        if (c == 1 || c == 2) leafGridCount++;
        if (c == 3) {
          final n1 = grid[(gy - 1) * gridSize + gx];
          final n2 = grid[(gy + 1) * gridSize + gx];
          final n3 = grid[gy * gridSize + (gx - 1)];
          final n4 = grid[gy * gridSize + (gx + 1)];
          if (n1 == 1 || n1 == 2 || n2 == 1 || n2 == 2 || n3 == 1 || n3 == 2 || n4 == 1 || n4 == 2) {
            spotEdges++;
          }
        }
      }
    }

    final greenRatio = greenHealthy / totalWeight;
    final yellowRatio = yellowChlorosis / totalWeight;
    final brownRatio = darkBrownSpot / totalWeight;
    final whiteRatio = whiteGray / totalWeight;

    final plantSignal = greenRatio + yellowRatio + brownRatio;
    final leafArea = plantSignal + (greenRatio > 0.10 ? whiteRatio : 0.0);

    if (plantSignal < 0.12) {
      return DiagnosisResult(
        disease: DiseaseInfo(
          id: 'unknown',
          crop: crop,
          title: 'Objek Daun Tidak Terdeteksi Jelas',
          scientificName: 'Confidence Rendah',
          severity: 'Tidak Dikenali',
          emoji: '❓',
          symptoms: [
            'Dominasi warna daun sangat rendah (${(plantSignal * 100).toStringAsFixed(1)}%)',
            'Foto kemungkinan terlalu gelap, buram, atau bukan daun Padi/Jagung/Cabai',
          ],
          cause:
              'Kamera tidak menangkap permukaan daun tanaman secara fokus atau pencahayaan kurang memadai.',
          solutions: [
            'Arahkan kamera lebih dekat (20–30 cm) ke permukaan daun yang bergejala',
            'Pastikan pencahayaan cukup terang dan tidak membelakangi matahari',
            'Pastikan tanaman yang difoto adalah Padi, Jagung, atau Cabai',
          ],
          products: const [],
        ),
        confidence: (0.25 + plantSignal).clamp(0.15, 0.44),
        usedTfliteModel: false,
        isUncertain: true,
        cropSelected: crop,
        zoneSelected: zone,
        imagePath: imagePath,
        imageWidth: imageWidth,
        imageHeight: imageHeight,
        fileSizeBytes: fileSizeBytes,
        timestamp: DateTime.now(),
      );
    }

    final whiteOnLeaf = leafArea > 0 ? whiteRatio / leafArea : 0.0;
    final brownOnLeaf = leafArea > 0 ? brownRatio / leafArea : 0.0;
    final yellowOnLeaf = leafArea > 0 ? yellowRatio / leafArea : 0.0;
    final spotDensity = leafGridCount > 0 ? spotEdges / leafGridCount : 0.0;

    String selectedId;
    double conf;

    // 1. Deteksi bintik-bintik kecil menyebar (Frog-Eye / Bercak Daun) pada daun kuning/hijau
    if (spotDensity >= 0.018 && brownOnLeaf >= 0.025 && (yellowOnLeaf + greenRatio) >= 0.30) {
      selectedId = 'bercak_daun_umum';
      conf = (0.76 + (spotDensity * 1.4) + (brownOnLeaf * 0.35)).clamp(0.76, 0.93);
    } else if (whiteOnLeaf >= 0.14 && greenRatio >= 0.12) {
      // 2. Deteksi serbuk putih embun tepung / kutu kebul
      selectedId = 'cabai_embun_tepung';
      conf = (0.73 + (whiteOnLeaf * 0.45)).clamp(0.72, 0.91);
    } else if (brownOnLeaf >= 0.16) {
      // 3. Bercak nekrosis / hawar luas
      selectedId = 'bercak_nekrosis';
      conf = (0.72 + (brownOnLeaf * 0.45)).clamp(0.70, 0.91);
    } else if (yellowOnLeaf >= 0.18) {
      // 4. Klorosis merata tanpa bintik
      selectedId = 'klorosis_hara';
      conf = (0.70 + (yellowOnLeaf * 0.45)).clamp(0.70, 0.89);
    } else {
      // 5. Sehat
      selectedId = 'tanaman_sehat';
      conf = (0.74 + (greenRatio * 0.30)).clamp(0.72, 0.93);
    }

    final disease = _diseaseDb[selectedId] ?? _diseaseDb['tanaman_sehat']!;

    return DiagnosisResult(
      disease: disease,
      confidence: conf,
      usedTfliteModel: false,
      isUncertain: conf < 0.60,
      cropSelected: disease.crop,
      zoneSelected: zone,
      imagePath: imagePath,
      imageWidth: imageWidth,
      imageHeight: imageHeight,
      fileSizeBytes: fileSizeBytes,
      timestamp: DateTime.now(),
    );
  }

  Future<void> saveDiagnosisToHistory(DiagnosisResult result) async {
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getStringList(_historyPrefsKey) ?? [];
    existing.insert(0, json.encode(result.toJson()));
    if (existing.length > 30) {
      existing.removeRange(30, existing.length);
    }
    await prefs.setStringList(_historyPrefsKey, existing);
  }

  Future<List<Map<String, dynamic>>> loadHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_historyPrefsKey) ?? [];
    return raw
        .map((item) => json.decode(item) as Map<String, dynamic>)
        .toList();
  }

  Future<void> clearHistory() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_historyPrefsKey);
  }

  static DiseaseInfo? getDiseaseInfo(String id) => _diseaseDb[id];

  static const Map<String, DiseaseInfo> _diseaseDb = {
    // ── 17 Kelas Model TFLite (Cabai, Jagung, Padi) ─────────────────────────
    'Cabai__bbwv2_infection': DiseaseInfo(
      id: 'Cabai__bbwv2_infection',
      crop: 'Cabai',
      title: 'Infeksi Virus BBWV2 Cabai',
      scientificName: 'Broad Bean Wilt Virus 2 (BBWV2)',
      severity: 'Tinggi',
      emoji: '🌶️',
      symptoms: [
        'Pola mosaik belang hijau muda-tua dan bercak klorotik pada daun cabai',
        'Daun mengalami malformasi/keriting ringan hingga pertumbuhan terhambat',
      ],
      cause: 'Infeksi virus BBWV2 yang ditularkan oleh serangga vektor kutu daun (aphids).',
      solutions: [
        'Kendalikan kutu daun vektor dengan insektisida berbahan aktif imidakloprid atau abamektin',
        'Pasang perangkap likat kuning di sekitar bedengan cabai',
        'Cabut dan musnahkan tanaman yang terinfeksi berat agar tidak menular',
      ],
      products: [
        DiseaseProduct(name: 'Insektisida Abamektin 18 EC', dose: '1 ml/L air', isPrimary: true),
        DiseaseProduct(name: 'Pupuk Asam Amino + Kalsium', dose: '2 g/L air'),
      ],
    ),
    'Cabai__healthy': DiseaseInfo(
      id: 'Cabai__healthy',
      crop: 'Cabai',
      title: 'Tanaman Cabai Sehat',
      scientificName: 'Capsicum annuum — Kondisi Optimal',
      severity: 'Sehat',
      emoji: '🌶️',
      symptoms: [
        'Helai daun hijau segar merata tanpa bercak maupun gejala mosaik',
        'Pertumbuhan pucuk dan bunga normal',
      ],
      cause: 'Kelembaban irigasi tetes dan nutrisi NPK kocor terjaga seimbang.',
      solutions: [
        'Pertahankan jadwal irigasi teratur dan hindari genangan air',
        'Lanjutkan pemantauan sensor dan balik daun secara berkala',
      ],
      products: [
        DiseaseProduct(name: 'Pupuk NPK 16-16-16 Kocor', dose: '20 g/tanaman', isPrimary: true),
      ],
    ),
    'Cabai__yellow_leaf_symptom': DiseaseInfo(
      id: 'Cabai__yellow_leaf_symptom',
      crop: 'Cabai',
      title: 'Daun Kuning Cabai (Yellow Leaf)',
      scientificName: 'Gemini Virus / Defisiensi Hara / Stres Daun',
      severity: 'Tinggi',
      emoji: '🌶️',
      symptoms: [
        'Daun cabai menguning cerah atau belang kuning disertai pengeritingan tepi daun',
        'Produktivitas bunga dan buah menurun jika tidak segera ditangani',
      ],
      cause: 'Dapat disebabkan oleh serangan kutu kebul pembawa Gemini Virus atau kekurangan unsur hara N/Mg.',
      solutions: [
        'Periksa balik daun; kendalikan kutu kebul/thrips dengan insektisida abamektin',
        'Berikan pupuk NPK seimbang + unsur mikro Mg & Ca',
        'Gunakan mulsa plastik perak dan yellow sticky trap untuk menekan vektor',
      ],
      products: [
        DiseaseProduct(name: 'Insektisida Abamektin / Imidakloprid', dose: '1 ml/L air', isPrimary: true),
        DiseaseProduct(name: 'Pupuk Kalsium + Magnesium', dose: '2 g/L air'),
      ],
    ),
    'Jagung__blight': DiseaseInfo(
      id: 'Jagung__blight',
      crop: 'Jagung',
      title: 'Hawar Daun Jagung (Blight)',
      scientificName: 'Exserohilum turcicum (Northern Corn Leaf Blight)',
      severity: 'Tinggi',
      emoji: '🌽',
      symptoms: [
        'Bercak memanjang berbentuk elips/cerutu berwarna kelabu kehijauan hingga coklat',
        'Menjalar dari daun bawah ke daun atas hingga mengering',
      ],
      cause: 'Jamur Exserohilum turcicum yang menyebar cepat saat kelembaban udara tinggi dan berembun.',
      solutions: [
        'Semprot fungisida berbahan aktif azoksistrobin, difenokonazol, atau mankozeb',
        'Buang sisa daun terinfeksi berat dan jaga jarak tanam tidak terlalu rapat',
        'Hindari penyiraman membasahi daun di sore hari',
      ],
      products: [
        DiseaseProduct(name: 'Fungisida Mankozeb 80 WP', dose: '2 g/L air', isPrimary: true),
        DiseaseProduct(name: 'Fungisida Difenokonazol', dose: '1 ml/L air'),
      ],
    ),
    'Jagung__common_rust': DiseaseInfo(
      id: 'Jagung__common_rust',
      crop: 'Jagung',
      title: 'Karat Daun Jagung (Common Rust)',
      scientificName: 'Puccinia sorghi',
      severity: 'Sedang',
      emoji: '🌽',
      symptoms: [
        'Bintik-bintik kecil menonjol (pustul) berwarna kuning jingga hingga coklat karat',
        'Menghasilkan serbuk spora berwarna karat di kedua sisi permukaan daun',
      ],
      cause: 'Infeksi jamur Puccinia sorghi yang dipicu suhu sejuk-hangat dan kelembaban tinggi.',
      solutions: [
        'Semprot fungisida protektif mankozeb atau propikonazol saat gejala awal muncul',
        'Pastikan drainase antar guludan lancar agar kelembaban tidak berlebih',
      ],
      products: [
        DiseaseProduct(name: 'Fungisida Mankozeb 80 WP', dose: '2 g/L air', isPrimary: true),
        DiseaseProduct(name: 'Pupuk Daun Mikro Lengkap', dose: '2 ml/L air'),
      ],
    ),
    'Jagung__gray_leaf_spot': DiseaseInfo(
      id: 'Jagung__gray_leaf_spot',
      crop: 'Jagung',
      title: 'Bercak Daun Kelabu Jagung (Gray Leaf Spot)',
      scientificName: 'Cercospora zeae-maydis',
      severity: 'Tinggi',
      emoji: '🌽',
      symptoms: [
        'Bercak sempit memanjang sejajar tulang daun berwarna coklat keabu-abuan dengan tepi kuning',
        'Bercak dapat menyatu menyebabkan daun mengering lebih awal',
      ],
      cause: 'Jamur Cercospora zeae-maydis yang bertahan pada sisa tanaman dan berkembang di kondisi lembab.',
      solutions: [
        'Aplikasikan fungisida berbahan aktif azoksistrobin atau propikonazol',
        'Pangkas daun bawah yang terinfeksi parah dan bersihkan gulma di sekitar lahan',
      ],
      products: [
        DiseaseProduct(name: 'Fungisida Azoksistrobin + Difenokonazol', dose: '1 ml/L air', isPrimary: true),
        DiseaseProduct(name: 'Fungisida Mankozeb 80 WP', dose: '2 g/L air'),
      ],
    ),
    'Jagung__healthy': DiseaseInfo(
      id: 'Jagung__healthy',
      crop: 'Jagung',
      title: 'Tanaman Jagung Sehat',
      scientificName: 'Zea mays — Kondisi Optimal',
      severity: 'Sehat',
      emoji: '🌽',
      symptoms: [
        'Helai daun lebar hijau tua merata, kokoh, dan bebas bercak penyakit',
      ],
      cause: 'Kelembaban tanah dan suplai hara pada zona jagung terjaga optimal.',
      solutions: [
        'Pertahankan penyiraman sesuai jadwal dan pantau kelembaban via tab Monitor',
      ],
      products: [
        DiseaseProduct(name: 'Pupuk NPK 15-15-15 (Pemeliharaan)', dose: 'Sesuai fase', isPrimary: true),
      ],
    ),
    'Padi__bacterial_leaf_blight': DiseaseInfo(
      id: 'Padi__bacterial_leaf_blight',
      crop: 'Padi',
      title: 'Hawar Daun Bakteri Padi (Kresek)',
      scientificName: 'Xanthomonas oryzae pv. oryzae',
      severity: 'Tinggi',
      emoji: '🌾',
      symptoms: [
        'Garis basah kekuningan dari ujung/tepi daun melebar menjadi bercak coklat kering (kresek)',
      ],
      cause: 'Bakteri Xanthomonas oryzae yang menyebar lewat air genangan dan angin saat kelembaban tinggi.',
      solutions: [
        'Keringkan petakan sawah secara berselang (irigasi intermiten)',
        'Kurangi sementara pemupukan Nitrogen (Urea) dan tambah Kalium (KCl)',
        'Semprot bakterisida berbahan aktif tembaga hidroksida',
      ],
      products: [
        DiseaseProduct(name: 'Bakterisida Tembaga Hidroksida', dose: '2 g/L air', isPrimary: true),
        DiseaseProduct(name: 'Pupuk KCl (Penguat Jaringan)', dose: '50 kg/Ha'),
      ],
    ),
    'Padi__bacterial_leaf_streak': DiseaseInfo(
      id: 'Padi__bacterial_leaf_streak',
      crop: 'Padi',
      title: 'Goresan Daun Bakteri Padi',
      scientificName: 'Xanthomonas oryzae pv. oryzicola',
      severity: 'Sedang',
      emoji: '🌾',
      symptoms: [
        'Garis-garis sempit memanjang tembus cahaya di antara tulang daun yang berubah kuning-jingga',
      ],
      cause: 'Infeksi bakteri akibat curah hujan tinggi, angin kencang, dan pemupukan N berlebih.',
      solutions: [
        'Atur pengairan berselang dan hindari pemupukan Urea berlebihan',
        'Aplikasikan bakterisida berbahan aktif tembaga jika serangan meluas',
      ],
      products: [
        DiseaseProduct(name: 'Bakterisida Tembaga Oksiklorida', dose: '2 g/L air', isPrimary: true),
      ],
    ),
    'Padi__bacterial_panicle_blight': DiseaseInfo(
      id: 'Padi__bacterial_panicle_blight',
      crop: 'Padi',
      title: 'Hawar Malai Bakteri Padi',
      scientificName: 'Burkholderia glumae',
      severity: 'Tinggi',
      emoji: '🌾',
      symptoms: [
        'Gabah pada malai berubah warna kecoklatan, hampa, dan tangkai malai tetap tegak',
      ],
      cause: 'Bakteri Burkholderia glumae yang aktif saat suhu malam hangat dan kelembaban tinggi pada fase berbunga.',
      solutions: [
        'Hindari penggenangan air terus-menerus dan jaga sanitasi lahan',
        'Gunakan benih sehat bersertifikat pada musim tanam berikutnya',
      ],
      products: [
        DiseaseProduct(name: 'Bakterisida Asam Oksolinik / Tembaga', dose: 'Sesuai label', isPrimary: true),
      ],
    ),
    'Padi__blast': DiseaseInfo(
      id: 'Padi__blast',
      crop: 'Padi',
      title: 'Penyakit Blas Padi (Leaf Blast)',
      scientificName: 'Pyricularia oryzae',
      severity: 'Tinggi',
      emoji: '🌾',
      symptoms: [
        'Bercak berbentuk belah ketupat (wajik) dengan pusat kelabu dan tepi coklat kemerahan',
      ],
      cause: 'Jamur Pyricularia oryzae yang dipicu embun tebal, jarak tanam rapat, dan kelebihan Urea.',
      solutions: [
        'Semprot fungisida sistemik berbahan aktif trisiklazol atau azoksistrobin',
        'Kurangi pemupukan Urea berlebih dan bersihkan gulma inang di pematang',
      ],
      products: [
        DiseaseProduct(name: 'Fungisida Trisiklazol 75 WP', dose: '1.5 g/L air', isPrimary: true),
        DiseaseProduct(name: 'Fungisida Azoksistrobin', dose: '1 ml/L air'),
      ],
    ),
    'Padi__brown_spot': DiseaseInfo(
      id: 'Padi__brown_spot',
      crop: 'Padi',
      title: 'Bercak Coklat Padi (Brown Spot)',
      scientificName: 'Bipolaris oryzae',
      severity: 'Sedang',
      emoji: '🌾',
      symptoms: [
        'Bercak bulat hingga oval berwarna coklat tua dengan tepi kekuningan pada daun dan gabah',
      ],
      cause: 'Jamur Bipolaris oryzae yang sering muncul pada tanah miskin hara Kalium atau stres air.',
      solutions: [
        'Semprot fungisida mankozeb atau propikonazol',
        'Lengkapi pemupukan berimbang terutama Kalium (KCl) dan bahan organik',
      ],
      products: [
        DiseaseProduct(name: 'Fungisida Mankozeb 80 WP', dose: '2 g/L air', isPrimary: true),
        DiseaseProduct(name: 'Pupuk KCl / NPK Berimbang', dose: 'Sesuai fase'),
      ],
    ),
    'Padi__dead_heart': DiseaseInfo(
      id: 'Padi__dead_heart',
      crop: 'Padi',
      title: 'Sundep / Penggerek Batang Padi',
      scientificName: 'Scirpophaga incertulas (Dead Heart)',
      severity: 'Tinggi',
      emoji: '🌾',
      symptoms: [
        'Pucuk daun tengah mati mengering (sundep) dan mudah dicabut dari pelepah',
      ],
      cause: 'Serangan larva ulat penggerek batang padi yang memotong pembuluh di dalam batang.',
      solutions: [
        'Aplikasikan insektisida sistemik berbahan aktif fipronil atau klorantraniliprol',
        'Kumpulkan kelompok telur ngengat di daun dan pasang lampu perangkap',
      ],
      products: [
        DiseaseProduct(name: 'Insektisida Klorantraniliprol / Fipronil', dose: '1.5 ml/L air', isPrimary: true),
      ],
    ),
    'Padi__downy_mildew': DiseaseInfo(
      id: 'Padi__downy_mildew',
      crop: 'Padi',
      title: 'Bulai / Downy Mildew Padi',
      scientificName: 'Sclerophthora macrospora',
      severity: 'Sedang',
      emoji: '🌾',
      symptoms: [
        'Daun mengalami klorosis memanjang, agak kaku/terpilin, dan pertumbuhan anakan terhambat',
      ],
      cause: 'Infeksi jamur/oomycete akibat benih atau tanah tergenang saat awal pertumbuhan.',
      solutions: [
        'Perbaiki drainase sawah dan cabut rumpun yang bergejala berat',
        'Gunakan fungisida berbahan aktif metalaksil bila diperlukan',
      ],
      products: [
        DiseaseProduct(name: 'Fungisida Metalaksil', dose: '1.5 g/L air', isPrimary: true),
      ],
    ),
    'Padi__hispa': DiseaseInfo(
      id: 'Padi__hispa',
      crop: 'Padi',
      title: 'Hama Hispa Padi',
      scientificName: 'Dicladispa armigera',
      severity: 'Sedang',
      emoji: '🌾',
      symptoms: [
        'Goresan memanjang berwarna putih transparan sejajar tulang daun akibat jaringan hijau dikikis hama',
      ],
      cause: 'Serangan kumbang dan larva Hispa yang mengikis permukaan atas daun padi.',
      solutions: [
        'Pangkas ujung daun yang mengandung larva dan kendalikan gulma di pematang',
        'Semprot insektisida kontak bila populasi melewati ambang batas',
      ],
      products: [
        DiseaseProduct(name: 'Insektisida Profenofos / Sipermetrin', dose: '1.5 ml/L air', isPrimary: true),
      ],
    ),
    'Padi__normal': DiseaseInfo(
      id: 'Padi__normal',
      crop: 'Padi',
      title: 'Tanaman Padi Sehat',
      scientificName: 'Oryza sativa — Kondisi Optimal',
      severity: 'Sehat',
      emoji: '🌾',
      symptoms: [
        'Daun hijau segar merata tanpa bercak penyakit maupun kerusakan hama',
      ],
      cause: 'Asupan air, pH tanah, dan pemupukan berimbang berada pada kondisi optimal.',
      solutions: [
        'Pertahankan tinggi air sawah dan pantau sensor secara berkala',
      ],
      products: [
        DiseaseProduct(name: 'Pupuk Organik Cair (Pemeliharaan)', dose: '2 ml/L', isPrimary: true),
      ],
    ),
    'Padi__tungro': DiseaseInfo(
      id: 'Padi__tungro',
      crop: 'Padi',
      title: 'Penyakit Tungro Padi',
      scientificName: 'Rice Tungro Virus (Nephotettix virescens)',
      severity: 'Tinggi',
      emoji: '🌾',
      symptoms: [
        'Daun berubah warna menjadi kuning hingga jingga dari ujung ke pangkal, tanaman kerdil',
      ],
      cause: 'Virus Tungro yang ditularkan oleh hama wereng hijau.',
      solutions: [
        'Kendalikan wereng hijau dengan insektisida berbahan aktif buprofezin atau imidakloprid',
        'Cabut dan benamkan rumpun bergejala berat agar tidak menjadi sumber penularan',
      ],
      products: [
        DiseaseProduct(name: 'Insektisida Imidakloprid / Buprofezin', dose: '1.5 ml/L air', isPrimary: true),
      ],
    ),

    // ── Entri Mode Fallback Visual Lokal ───────────────────────────────────
    'bercak_daun_umum': DiseaseInfo(
      id: 'bercak_daun_umum',
      crop: 'Padi / Jagung / Cabai',
      title: 'Bercak Daun / Hawar Daun',
      scientificName: 'Infeksi Jamur Bercak Daun',
      severity: 'Tinggi',
      emoji: '🍂',
      symptoms: [
        'Terdapat bintik-bintik kecil berwarna coklat/hitam atau kelabu dengan tepi kekuningan (halo)',
        'Bercak menyebar di permukaan daun dan berisiko membuat daun menguning/mengering',
      ],
      cause:
          'Infeksi jamur bercak daun (seperti Cercospora pada cabai/jagung atau Brown Spot pada padi) akibat kelembaban tinggi.',
      solutions: [
        'Petik dan musnahkan daun berbercak parah agar spora tidak menyebar ke daun sehat',
        'Semprot fungisida berbahan aktif mankozeb, klorotalonil, atau azoksistrobin secara merata',
        'Hindari penyiraman membasahi daun di sore/malam hari; fokuskan air ke perakaran',
      ],
      products: [
        DiseaseProduct(name: 'Fungisida Mankozeb 80 WP', dose: '2 g/L air', isPrimary: true),
        DiseaseProduct(name: 'Fungisida Azoksistrobin + Difenokonazol', dose: '1 ml/L air'),
      ],
    ),
    'padi_sehat': DiseaseInfo(
      id: 'padi_sehat',
      crop: 'Padi',
      title: 'Tanaman Padi Sehat',
      scientificName: 'Oryza sativa — Kondisi Optimal',
      severity: 'Sehat',
      emoji: '🌾',
      symptoms: [
        'Warna daun hijau segar merata tanpa bercak nekrosis',
        'Tidak ditemukan gejala klorosis atau layu pada pucuk',
      ],
      cause: 'Asupan air, unsur hara NPK, dan pH tanah berada pada rentang ideal.',
      solutions: [
        'Pertahankan tinggi air atau kelembaban tanah sesuai fase tumbuh',
        'Lanjutkan pemantauan sensor berkala melalui tab Monitor',
      ],
      products: [
        DiseaseProduct(name: 'Pupuk Organik Cair (Pemeliharaan)', dose: '2 ml/L', isPrimary: true),
      ],
    ),
    'padi_defisiensi_nitrogen': DiseaseInfo(
      id: 'padi_defisiensi_nitrogen',
      crop: 'Padi',
      title: 'Defisiensi Nitrogen (Klorosis)',
      scientificName: 'Kekurangan Unsur Hara N',
      severity: 'Sedang',
      emoji: '🌾',
      symptoms: [
        'Daun menguning (klorosis) dimulai dari daun tua bagian bawah',
        'Anakan padi lebih sedikit dan pertumbuhan agak terhambat',
        'Warna hijau daun memudar merata ke arah ujung daun',
      ],
      cause:
          'Kekurangan unsur Nitrogen (N) akibat pencucian hara oleh hujan lebat, pemupukan kurang, atau pH tanah terlalu masam (< 5.5).',
      solutions: [
        'Berikan pupuk susulan Urea 100–150 kg/Ha sesuai Permentan No. 13/2022',
        'Cek pH tanah terlebih dahulu; lakukan pengapuran jika pH < 5.5',
        'Tunda pemupukan jika diprakirakan hujan lebat > 20 mm dalam 24 jam',
      ],
      products: [
        DiseaseProduct(name: 'Pupuk Urea Bersubsidi / Pusri', dose: '100 kg/Ha', isPrimary: true),
        DiseaseProduct(name: 'NPK Phonska 15-15-15', dose: '150 kg/Ha'),
      ],
    ),
    'padi_hawar_daun': DiseaseInfo(
      id: 'padi_hawar_daun',
      crop: 'Padi',
      title: 'Hawar Daun Bakteri (Kresek)',
      scientificName: 'Xanthomonas oryzae pv. oryzae',
      severity: 'Tinggi',
      emoji: '🦠',
      symptoms: [
        'Garis-garis basah kekuningan di tepi daun yang melebar menjadi bercak coklat kering',
        'Daun menggulung, layu, dan mengering seperti terbakar (kresek)',
      ],
      cause:
          'Infeksi bakteri Xanthomonas oryzae yang cepat menyebar saat kelembaban tinggi, genangan air berlebih, dan pemupukan Nitrogen berlebihan.',
      solutions: [
        'Keringkan petakan sawah secara berselang (irigasi intermiten) untuk menekan bakteri',
        'Kurangi sementara dosis pupuk Urea dan tambah Kalium (KCl) untuk memperkuat dinding sel',
        'Aplikasikan bakterisida berbahan aktif tembaga hidroksida sesuai dosis anjuran',
      ],
      products: [
        DiseaseProduct(name: 'Bakterisida Tembaga Hidroksida', dose: '2 g/L air', isPrimary: true),
        DiseaseProduct(name: 'Pupuk KCl (Penguat Jaringan)', dose: '50 kg/Ha'),
      ],
    ),
    'padi_blast': DiseaseInfo(
      id: 'padi_blast',
      crop: 'Padi',
      title: 'Penyakit Blas Padi (Blast)',
      scientificName: 'Pyricularia oryzae',
      severity: 'Tinggi',
      emoji: '🍄',
      symptoms: [
        'Bercak berbentuk belah ketupat (wajik) dengan pusat kelabu dan tepi coklat kemerahan',
        'Bercak dapat menyatu menyebabkan daun mengering dan malai patah (blas leher)',
      ],
      cause:
          'Jamur patogen Pyricularia oryzae yang dipicu embun pagi tinggi, jarak tanam terlalu rapat, dan kelebihan pupuk N.',
      solutions: [
        'Semprot fungisida sistemik berbahan aktif trisiklazol atau azoksistrobin pada pagi/sore hari',
        'Atur pengairan agar kelembaban kanopi tidak jenuh sepanjang malam',
        'Bersihkan gulma inang di pematang sawah',
      ],
      products: [
        DiseaseProduct(name: 'Fungisida Trisiklazol 75 WP', dose: '1.5 g/L', isPrimary: true),
        DiseaseProduct(name: 'Fungisida Azoksistrobin + Difenokonazol', dose: '1 ml/L'),
      ],
    ),
    'jagung_sehat': DiseaseInfo(
      id: 'jagung_sehat',
      crop: 'Jagung',
      title: 'Tanaman Jagung Sehat',
      scientificName: 'Zea mays — Kondisi Optimal',
      severity: 'Sehat',
      emoji: '🌽',
      symptoms: [
        'Helai daun lebar berwarna hijau tua mengkilap dan kokoh',
        'Tidak tampak pustul karat maupun bercak memanjang',
      ],
      cause: 'Kelembaban tanah dan suplai hara pada zona jagung terjaga optimal.',
      solutions: [
        'Pertahankan penyiraman terjadwal tanpa genangan berlebih',
        'Pantau prediksi kelembaban 24 jam di menu Rekomendasi AI',
      ],
      products: [
        DiseaseProduct(name: 'Pupuk NPK 15-15-15 (Pemeliharaan)', dose: 'Sesuai fase', isPrimary: true),
      ],
    ),
    'jagung_karat_daun': DiseaseInfo(
      id: 'jagung_karat_daun',
      crop: 'Jagung',
      title: 'Karat Daun Jagung',
      scientificName: 'Puccinia sorghi / Puccinia polysora',
      severity: 'Sedang',
      emoji: '🌽',
      symptoms: [
        'Bintik-bintik kecil menonjol (pustul) berwarna kuning jingga hingga coklat karat di permukaan daun',
        'Serbuk spora berwarna karat menempel saat daun disentuh',
      ],
      cause: 'Infeksi jamur Puccinia pada kondisi udara lembab dan suhu hangat (25–30°C).',
      solutions: [
        'Pangkas daun bawah yang terinfeksi berat untuk mengurangi sumber spora',
        'Semprot fungisida berbahan aktif mankozeb atau propikonazol secara merata',
        'Pastikan drainase guludan lancar agar kelembaban udara mikro tidak terlalu tinggi',
      ],
      products: [
        DiseaseProduct(name: 'Fungisida Mankozeb 80 WP', dose: '2 g/L air', isPrimary: true),
        DiseaseProduct(name: 'Pupuk Daun Mikro Lengkap', dose: '2 ml/L air'),
      ],
    ),
    'jagung_hawar_daun': DiseaseInfo(
      id: 'jagung_hawar_daun',
      crop: 'Jagung',
      title: 'Hawar Daun Jagung',
      scientificName: 'Exserohilum turcicum',
      severity: 'Tinggi',
      emoji: '🍂',
      symptoms: [
        'Bercak memanjang berbentuk elips/cerutu berwarna abu-abu kehijauan hingga coklat',
        'Luka bermula dari daun bawah lalu menjalar ke daun atas hingga mengering',
      ],
      cause: 'Jamur Exserohilum turcicum yang berkembang pesat saat cuaca berembun dan hujan berkepanjangan.',
      solutions: [
        'Aplikasikan fungisida berbahan aktif difenokonazol atau mankozeb',
        'Buang dan musnahkan sisa daun yang terinfeksi parah dari area kebun',
        'Hindari penyiraman dari atas (sprinkler) pada sore hari',
      ],
      products: [
        DiseaseProduct(name: 'Fungisida Difenokonazol', dose: '1 ml/L air', isPrimary: true),
        DiseaseProduct(name: 'Fungisida Mankozeb', dose: '2 g/L air'),
      ],
    ),
    'cabai_sehat': DiseaseInfo(
      id: 'cabai_sehat',
      crop: 'Cabai',
      title: 'Tanaman Cabai Sehat',
      scientificName: 'Capsicum annuum — Kondisi Optimal',
      severity: 'Sehat',
      emoji: '🌶️',
      symptoms: [
        'Daun rata, tidak keriting, dan berwarna hijau segar',
        'Buah dan pucuk tumbuh normal tanpa bercak busuk',
      ],
      cause: 'Kondisi iklim mikro, kelembaban irigasi tetes, dan nutrisi kocor seimbang.',
      solutions: [
        'Pertahankan irigasi tetes teratur (hindari tanah tergenang)',
        'Lakukan pengamatan rutin bagian bawah daun terhadap kutu daun/thrips',
      ],
      products: [
        DiseaseProduct(name: 'Pupuk NPK 16-16-16 Kocor', dose: '20 g/tanaman', isPrimary: true),
      ],
    ),
    'cabai_antraknosa': DiseaseInfo(
      id: 'cabai_antraknosa',
      crop: 'Cabai',
      title: 'Antraknosa / Patek Cabai',
      scientificName: 'Colletotrichum capsici',
      severity: 'Tinggi',
      emoji: '🌶️',
      symptoms: [
        'Bercak coklat kehitaman agak cekung pada buah atau daun dengan lingkaran konsentris',
        'Buah membusuk basah saat lembab lalu mengering mengeriput',
      ],
      cause: 'Infeksi jamur Colletotrichum capsici yang menular lewat percikan air hujan dan buah yang sudah busuk.',
      solutions: [
        'Petik segera seluruh buah dan daun bergejala lalu musnahkan di luar lahan',
        'Semprot fungisida protektif (klorotalonil / propineb) secara bergantian',
        'Perbaiki drainase bedengan dan hindari menyiram membasahi daun/buah di sore hari',
      ],
      products: [
        DiseaseProduct(name: 'Fungisida Klorotalonil 75 WP', dose: '2 g/L air', isPrimary: true),
        DiseaseProduct(name: 'Fungisida Azoksistrobin', dose: '1 ml/L air'),
      ],
    ),
    'cabai_keriting_kuning': DiseaseInfo(
      id: 'cabai_keriting_kuning',
      crop: 'Cabai',
      title: 'Keriting Daun & Virus Kuning',
      scientificName: 'Gemini Virus / Serangan Thrips & Kutu Kebul',
      severity: 'Tinggi',
      emoji: '🦟',
      symptoms: [
        'Daun muda menguning cerah (mosaik) dan tepinya mengeriting ke atas atau ke bawah',
        'Pertumbuhan pucuk kerdil dan bunga mudah rontok',
      ],
      cause: 'Ditular oleh hama vektor kutu kebul (Bemisia tabaci) atau thrips yang bersembunyi di balik daun.',
      solutions: [
        'Kendalikan vektor kutu kebul/thrips dengan insektisida abamektin atau imidakloprid',
        'Pasang perangkap likat kuning (yellow sticky trap) di sekitar bedengan',
        'Berikan pupuk asam amino & kalsium untuk membantu pemulihan pucuk baru',
      ],
      products: [
        DiseaseProduct(name: 'Insektisida Abamektin 18 EC', dose: '1 ml/L air', isPrimary: true),
        DiseaseProduct(name: 'Pupuk Kalsium Boron + Asam Amino', dose: '2 g/L air'),
      ],
    ),
    'cabai_bercak_daun': DiseaseInfo(
      id: 'cabai_bercak_daun',
      crop: 'Cabai (Padi / Jagung / Cabai)',
      title: 'Bercak Daun Cercospora (Mata Katak)',
      scientificName: 'Cercospora capsici (Frog-Eye Leaf Spot)',
      severity: 'Tinggi',
      emoji: '🌶️',
      symptoms: [
        'Bintik-bintik kecil berwarna coklat/hitam dengan bagian tengah keabu-abuan',
        'Tepi bercak dikelilingi cincin kekuningan (halo) yang menyebar di permukaan daun',
        'Daun berangsur menguning menyeluruh dan mudah rontok',
      ],
      cause:
          'Infeksi jamur Cercospora capsici yang berkembang pesat pada kelembaban tinggi, percikan air hujan, dan sirkulasi udara tajuk yang rapat.',
      solutions: [
        'Petik dan musnahkan daun berbercak parah agar spora tidak menyebar ke daun muda',
        'Semprot fungisida berbahan aktif mankozeb, klorotalonil, atau azoksistrobin secara merata',
        'Hindari penyiraman membasahi daun di sore/malam hari; fokuskan air ke perakaran',
        'Perbaiki drainase bedengan dan bersihkan gulma di sekitar tanaman',
      ],
      products: [
        DiseaseProduct(name: 'Fungisida Mankozeb 80 WP', dose: '2 g/L air', isPrimary: true),
        DiseaseProduct(name: 'Fungisida Azoksistrobin + Difenokonazol', dose: '1 ml/L air'),
      ],
    ),
    'cabai_embun_tepung': DiseaseInfo(
      id: 'cabai_embun_tepung',
      crop: 'Cabai (Padi / Jagung / Cabai)',
      title: 'Embun Tepung / Infeksi Jamur Putih',
      scientificName: 'Leveillula taurica / Oidium sp.',
      severity: 'Tinggi',
      emoji: '🍄',
      symptoms: [
        'Terdapat lapisan atau bercak putih keabuan menyerupai tepung di permukaan daun',
        'Permukaan daun tampak kusam dan berisiko mengering atau rontok jika dibiarkan',
      ],
      cause:
          'Infeksi jamur embun tepung (Powdery Mildew) atau koloni hama kutu kebul/kutu putih akibat kelembaban mikro tinggi dan sirkulasi udara kurang lancar.',
      solutions: [
        'Pangkas dan buang daun yang tertutup bercak putih berat agar tidak menular',
        'Semprot fungisida berbahan aktif belerang (sulfur) atau azoksistrobin pada pagi hari',
        'Jika ditemukan serangga putih kecil di balik daun, tambahkan insektisida abamektin',
        'Kurangi penyiraman pada kanopi daun dan atur jarak tanam agar lebih terbuka',
      ],
      products: [
        DiseaseProduct(name: 'Fungisida Sulfur / Azoksistrobin', dose: '1.5 g/L air', isPrimary: true),
        DiseaseProduct(name: 'Insektisida Abamektin (jika ada kutu kebul)', dose: '1 ml/L air'),
      ],
    ),
    'bercak_nekrosis': DiseaseInfo(
      id: 'bercak_nekrosis',
      crop: 'Padi / Jagung / Cabai',
      title: 'Bercak Daun / Hawar Nekrosis',
      scientificName: 'Infeksi Jamur / Bakteri Daun',
      severity: 'Tinggi',
      emoji: '🍂',
      symptoms: [
        'Tampak bercak kecoklatan hingga kehitaman pada jaringan daun',
        'Area tepi daun mulai mengering akibat kerusakan jaringan klorofil',
      ],
      cause:
          'Serangan patogen jamur atau bakteri (seperti Hawar Daun, Blast, atau Antraknosa) yang berkembang saat kelembaban tinggi.',
      solutions: [
        'Petik bagian daun yang berbercak parah dan jauhkan dari lahan',
        'Semprot fungisida protektif/sistemik (mankozeb atau difenokonazol) sesuai anjuran',
        'Hindari penyiraman membasahi daun di sore/malam hari',
      ],
      products: [
        DiseaseProduct(name: 'Fungisida Mankozeb 80 WP', dose: '2 g/L air', isPrimary: true),
        DiseaseProduct(name: 'Fungisida Difenokonazol', dose: '1 ml/L air'),
      ],
    ),
    'klorosis_hara': DiseaseInfo(
      id: 'klorosis_hara',
      crop: 'Padi / Jagung / Cabai',
      title: 'Klorosis / Kekurangan Unsur Hara',
      scientificName: 'Defisiensi Nitrogen (N) / Gejala Awal Virus',
      severity: 'Sedang',
      emoji: '🌿',
      symptoms: [
        'Warna daun menguning cukup dominan dan kehijauan memudar',
        'Berpotensi menghambat fotosintesis dan pertumbuhan tanaman',
      ],
      cause:
          'Kekurangan unsur hara Nitrogen/Magnesium atau gejala awal serangan hama vektor pengisap cairan daun.',
      solutions: [
        'Berikan pupuk susulan Urea atau NPK seimbang sesuai kebutuhan komoditas',
        'Periksa pH tanah dan bagian bawah daun untuk memastikan tidak ada kutu daun',
      ],
      products: [
        DiseaseProduct(name: 'Pupuk NPK 15-15-15 / Urea', dose: 'Sesuai dosis zona', isPrimary: true),
      ],
    ),
    'tanaman_sehat': DiseaseInfo(
      id: 'tanaman_sehat',
      crop: 'Padi / Jagung / Cabai',
      title: 'Daun Tanaman Sehat',
      scientificName: 'Kondisi Klorofil Optimal',
      severity: 'Sehat',
      emoji: '🌱',
      symptoms: [
        'Warna hijau daun merata tanpa dominasi bercak putih, kuning, atau coklat',
      ],
      cause: 'Kelembaban dan asupan nutrisi tanaman terpantau baik.',
      solutions: [
        'Pertahankan jadwal penyiraman dan pemupukan berimbang',
        'Pantau kondisi sensor lahan secara berkala melalui tab Monitor',
      ],
      products: [
        DiseaseProduct(name: 'Pupuk Organik Cair (Pemeliharaan)', dose: '2 ml/L air', isPrimary: true),
      ],
    ),
  };
}
