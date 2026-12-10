import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';

import 'package:jaga_tani/core/theme/app_colors.dart';
import 'package:jaga_tani/data/services/chatbot_service.dart';

class AiChatScreen extends StatefulWidget {
  const AiChatScreen({super.key});

  @override
  State<AiChatScreen> createState() => _AiChatScreenState();
}

class _AiChatScreenState extends State<AiChatScreen> {
  final _controller = TextEditingController();
  final _scroll = ScrollController();
  final _picker = ImagePicker();

  List<PesanChatbot> _riwayat = [];
  bool _sedangMengetik = false;
  Uint8List? _fotoPreview;
  String? _fotoBase64;

  @override
  void initState() {
    super.initState();
    _muatRiwayat();
  }

  @override
  void dispose() {
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _muatRiwayat() async {
    final data = await ChatbotService.muatRiwayat();
    if (!mounted) return;
    setState(() => _riwayat = data);
    _gulirKeBawah();
  }

  void _gulirKeBawah() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _pilihFoto() async {
    final sumber = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera),
              title: const Text('Kamera'),
              onTap: () => Navigator.pop(ctx, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: const Text('Galeri'),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (sumber == null) return;

    try {
      final file = await _picker.pickImage(source: sumber, imageQuality: 90);
      if (file == null) return;
      final bytes = await file.readAsBytes();
      final base64Gambar = await ChatbotService.kompresKeBase64(bytes);
      if (!mounted) return;
      setState(() {
        _fotoPreview = bytes;
        _fotoBase64 = base64Gambar;
      });
    } catch (_) {
      _tampilkanPesan('Foto tidak bisa dibuka. Coba foto lain.');
    }
  }

  void _hapusFotoTerpilih() {
    setState(() {
      _fotoPreview = null;
      _fotoBase64 = null;
    });
  }

  Future<void> _kirim() async {
    final teks = _controller.text.trim();
    if ((teks.isEmpty && _fotoBase64 == null) || _sedangMengetik) return;

    final gambarKirim = _fotoBase64;
    final previewKirim = _fotoPreview;
    final pesanUser = PesanChatbot(
      role: 'user',
      content: teks.isEmpty ? 'Tolong jelaskan foto ini.' : teks,
      punyaGambar: gambarKirim != null,
    );

    setState(() {
      _riwayat.add(pesanUser);
      _controller.clear();
      _fotoPreview = null;
      _fotoBase64 = null;
      _sedangMengetik = true;
    });
    _gulirKeBawah();
    await ChatbotService.simpanRiwayat(_riwayat);

    try {
      final hasil = await ChatbotService.kirim(
        riwayat: _riwayat,
        gambarBase64: gambarKirim == null ? const [] : [gambarKirim],
      );
      if (!mounted) return;
      setState(() {
        _riwayat.add(PesanChatbot(
          role: 'assistant',
          content: hasil.gambarDiabaikan
              ? '${hasil.balasan}\n\n(Catatan: foto tidak bisa dianalisis saat ini, jawaban hanya berdasarkan teks.)'
              : hasil.balasan,
        ));
      });
    } catch (e) {
      // Gagal: batalkan pesan terakhir supaya pengguna bisa mencoba lagi.
      if (!mounted) return;
      setState(() {
        _riwayat.remove(pesanUser);
        _controller.text = teks;
        _fotoBase64 = gambarKirim;
        _fotoPreview = previewKirim;
      });
      _tampilkanPesan(e is ChatbotException ? e.pesan : 'Terjadi kesalahan. Coba lagi.');
    } finally {
      if (mounted) setState(() => _sedangMengetik = false);
      await ChatbotService.simpanRiwayat(_riwayat);
      _gulirKeBawah();
    }
  }

  Future<void> _hapusRiwayat() async {
    final yakin = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus percakapan?'),
        content: const Text('Riwayat chat di perangkat ini akan dihapus.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Hapus')),
        ],
      ),
    );
    if (yakin != true) return;
    setState(() => _riwayat = []);
    await ChatbotService.hapusRiwayat();
  }

  void _tampilkanPesan(String teks) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(teks)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.primary,
        elevation: 0,
        iconTheme: const IconThemeData(color: Colors.white),
        title: Text(
          '💬 Chatbot Jaga Tani',
          style: GoogleFonts.spaceGrotesk(
            color: Colors.white,
            fontWeight: FontWeight.w800,
            fontSize: 18,
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Hapus percakapan',
            icon: const Icon(Icons.delete_outline, color: Colors.white),
            onPressed: _riwayat.isEmpty ? null : _hapusRiwayat,
          ),
        ],
      ),
      body: Column(
        children: [
          _buildDisclaimer(),
          Expanded(
            child: ListView(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              children: [
                _bubble(const PesanChatbot(
                  role: 'assistant',
                  content:
                      'Halo! Saya asisten pertanian Jaga Tani. Tanyakan seputar padi, jagung, cabai, irigasi, atau pemupukan. Anda juga bisa kirim foto daun untuk dibantu periksa.',
                )),
                ..._riwayat.map(_bubble),
                if (_sedangMengetik) _bubbleMengetik(),
              ],
            ),
          ),
          _buildInput(),
        ],
      ),
    );
  }

  Widget _buildDisclaimer() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: const Color(0xFFFFF9E6),
      child: Text(
        'Jawaban AI bisa keliru. Untuk keputusan penanganan, konsultasikan dengan penyuluh atau ahli pertanian.',
        style: GoogleFonts.spaceGrotesk(fontSize: 11, color: AppColors.textSecondary),
      ),
    );
  }

  Widget _bubble(PesanChatbot p) {
    final isUser = p.role == 'user';
    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.78),
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isUser ? AppColors.accent : Colors.white,
          border: Border.all(color: Colors.black, width: 2),
          borderRadius: BorderRadius.circular(14),
          boxShadow: const [
            BoxShadow(color: Colors.black, offset: Offset(3, 3), blurRadius: 0),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (p.punyaGambar)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '📷 Foto terlampir',
                  style: GoogleFonts.spaceGrotesk(fontSize: 11, color: AppColors.textSecondary),
                ),
              ),
            SelectableText(
              p.content,
              style: GoogleFonts.spaceGrotesk(
                fontSize: 14,
                height: 1.4,
                color: AppColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _bubbleMengetik() {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: Colors.black, width: 2),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 10),
            Text(
              'Sedang mengetik...',
              style: GoogleFonts.spaceGrotesk(fontSize: 13, color: AppColors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInput() {
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: Colors.black, width: 2)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_fotoPreview != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8, left: 6),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.memory(_fotoPreview!, height: 72, width: 72, fit: BoxFit.cover),
                    ),
                    Positioned(
                      right: -8,
                      top: -8,
                      child: GestureDetector(
                        onTap: _hapusFotoTerpilih,
                        child: const CircleAvatar(
                          radius: 11,
                          backgroundColor: Colors.black,
                          child: Icon(Icons.close, size: 14, color: Colors.white),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            Row(
              children: [
                IconButton(
                  tooltip: 'Lampirkan foto',
                  onPressed: _sedangMengetik ? null : _pilihFoto,
                  icon: const Icon(Icons.add_a_photo_outlined),
                ),
                Expanded(
                  child: TextField(
                    controller: _controller,
                    maxLength: 500,
                    minLines: 1,
                    maxLines: 4,
                    textInputAction: TextInputAction.newline,
                    decoration: const InputDecoration(
                      counterText: '',
                      hintText: 'Tulis pertanyaan...',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton(
                  tooltip: 'Kirim',
                  onPressed: _sedangMengetik ? null : _kirim,
                  icon: Icon(Icons.send_rounded, color: AppColors.primary),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}