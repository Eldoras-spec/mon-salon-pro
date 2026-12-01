// Mon Salon Pro — écran « QR code vitrine » (maquette Claude Design, option 2a).
//
// Le gérant imprime l'affiche A5 et la colle sur sa vitrine ; les passants
// scannent le QR code et réservent sur la page vitrine du site
// ($kSiteOrigin/v/{salonId}), sans code WhatsApp.
//
// OwnerVitrineQrPage (en bas du fichier) branche l'écran sur le salon :
// QR code (qr_flutter), affiche PDF (pdf), QR seul en PNG, partage du lien.

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/site_config.dart';
import '../providers/owner_providers.dart';
import '../services/app_localizations.dart';

// ───────────── Couleurs ─────────────
const Color kVitrineCream = Color(0xFFF5F1EA);
const Color kVitrineCard = Color(0xFFFFFFFF);
const Color kVitrineBorder = Color(0xFFE4DED3);
const Color kVitrineCta = Color(0xFF558148);
const Color kVitrineDeep = Color(0xFF2E3A28);
const Color kVitrineMint = Color(0xFFBFE0AE);
const Color kVitrineMuted = Color(0xFF5E6557);

// ───────────── Polices ─────────────
// Titres : Playfair Display (arabe : Noto Naskh Arabic).
// Texte : Plus Jakarta Sans (arabe : Noto Kufi Arabic).
TextStyle vitrineTitleStyle({double size = 30, Color color = kVitrineDeep, double height = 1.15}) {
  return GoogleFonts.playfairDisplay(
    fontSize: size,
    fontWeight: FontWeight.w600,
    height: height,
    color: color,
  ).copyWith(fontFamilyFallback: [GoogleFonts.notoNaskhArabic().fontFamily!]);
}

TextStyle vitrineTextStyle({
  double size = 15,
  FontWeight weight = FontWeight.w400,
  Color color = kVitrineDeep,
  double height = 1.5,
}) {
  return GoogleFonts.plusJakartaSans(
    fontSize: size,
    fontWeight: weight,
    height: height,
    color: color,
  ).copyWith(fontFamilyFallback: [GoogleFonts.notoKufiArabic().fontFamily!]);
}

// ───────────── Chaînes ─────────────
// Clés attendues par tr(key). Les valeurs françaises servent de repli tant que
// l'écran n'est pas branché sur les traductions de l'app.
const Map<String, String> kVitrineQrDefaultStrings = {
  'vitrine_qr_title': 'QR code vitrine',
  'vitrine_qr_lead': 'Les passants réservent en scannant votre vitrine, sans attendre sur place.',
  'vitrine_qr_download_pdf': 'Télécharger l’affiche (PDF)',
  'vitrine_qr_download_png': 'Télécharger le QR code seul (PNG)',
  'vitrine_qr_share': 'Partager',
  'vitrine_qr_open_client_page': 'Voir la page client',
  'vitrine_qr_how_title': 'Comment ça marche',
  'vitrine_qr_step1': 'Imprimez l’affiche et collez-la sur votre vitrine.',
  'vitrine_qr_step2':
      'Le passant scanne, choisit sa prestation, l’employée ou « peu importe », puis « dès que possible » (premier créneau libre) ou l’heure de son choix, et donne son numéro WhatsApp — aucun code à saisir.',
  'vitrine_qr_step3':
      'Le rendez-vous apparaît directement dans votre agenda comme une réservation invité, et le client reçoit un rappel WhatsApp (15 ou 30 min avant s’il a choisi « dès que possible »).',
  'vitrine_qr_note': 'Fonction incluse dans toutes les formules.',
  'vitrine_qr_back': 'Retour',
  'vitrine_qr_share_text': 'Réservez votre passage chez {salon} : {url}',
  'vitrine_qr_error': 'Une erreur est survenue. Réessayez.',
};

String _defaultTr(String key) => kVitrineQrDefaultStrings[key] ?? key;

enum _VitrineAction { pdf, png, share, clientPage }

// ───────────── Écran ─────────────
class OwnerVitrineQrScreen extends StatefulWidget {
  const OwnerVitrineQrScreen({
    super.key,
    required this.salonName,
    required this.qr,
    required this.onDownloadPdf,
    required this.onDownloadPng,
    required this.onShare,
    required this.onOpenClientPage,
    this.salonLogo,
    this.salonInitials,
    this.posterKey,
    this.tr = _defaultTr,
  });

  final String salonName;

  /// Logo du salon. S'il est nul, [salonInitials] est affiché à la place.
  final ImageProvider? salonLogo;
  final String? salonInitials;

  /// Widget QR code du salon (carré, fond transparent ou blanc).
  final Widget qr;

  final FutureOr<void> Function() onDownloadPdf;
  final FutureOr<void> Function() onDownloadPng;
  final FutureOr<void> Function() onShare;
  final FutureOr<void> Function() onOpenClientPage;

  /// Clé du RepaintBoundary de l'aperçu, pour exporter l'affiche en image.
  final GlobalKey? posterKey;

  /// Traduction : reçoit une clé « vitrine_qr.* » et renvoie le texte.
  final String Function(String key) tr;

  @override
  State<OwnerVitrineQrScreen> createState() => _OwnerVitrineQrScreenState();
}

class _OwnerVitrineQrScreenState extends State<OwnerVitrineQrScreen> {
  _VitrineAction? _busy;

  Future<void> _run(_VitrineAction action, FutureOr<void> Function() callback) async {
    if (_busy != null) return;
    setState(() => _busy = action);
    try {
      await callback();
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tr = widget.tr;
    final locked = _busy != null;

    return Scaffold(
      backgroundColor: kVitrineCream,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsetsDirectional.fromSTEB(20, 4, 20, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: _BackButton(tooltip: tr('vitrine_qr_back')),
              ),
              const SizedBox(height: 16),
              Text(tr('vitrine_qr_title'), style: vitrineTitleStyle()),
              const SizedBox(height: 8),
              Text(tr('vitrine_qr_lead'), style: vitrineTextStyle(color: kVitrineMuted)),
              const SizedBox(height: 20),

              // Aperçu de l'affiche
              Container(
                padding: const EdgeInsets.all(22),
                decoration: BoxDecoration(
                  color: kVitrineCard,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: kVitrineBorder),
                ),
                alignment: Alignment.center,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 224),
                  child: RepaintBoundary(
                    key: widget.posterKey,
                    child: VitrinePosterPreview(
                      salonName: widget.salonName,
                      logo: widget.salonLogo,
                      initials: widget.salonInitials,
                      qr: widget.qr,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Actions
              _PrimaryButton(
                icon: Icons.download_rounded,
                label: tr('vitrine_qr_download_pdf'),
                loading: _busy == _VitrineAction.pdf,
                onPressed: locked ? null : () => _run(_VitrineAction.pdf, widget.onDownloadPdf),
              ),
              const SizedBox(height: 8),
              _SecondaryButton(
                icon: Icons.qr_code_2_rounded,
                label: tr('vitrine_qr_download_png'),
                loading: _busy == _VitrineAction.png,
                onPressed: locked ? null : () => _run(_VitrineAction.png, widget.onDownloadPng),
              ),
              const SizedBox(height: 8),
              _SecondaryButton(
                icon: Icons.ios_share_rounded,
                label: tr('vitrine_qr_share'),
                loading: _busy == _VitrineAction.share,
                onPressed: locked ? null : () => _run(_VitrineAction.share, widget.onShare),
              ),
              const SizedBox(height: 8),
              _SecondaryButton(
                icon: Icons.open_in_new_rounded,
                label: tr('vitrine_qr_open_client_page'),
                loading: _busy == _VitrineAction.clientPage,
                onPressed: locked ? null : () => _run(_VitrineAction.clientPage, widget.onOpenClientPage),
              ),
              const SizedBox(height: 30),

              // Comment ça marche
              Text(tr('vitrine_qr_how_title'), style: vitrineTitleStyle(size: 22, height: 1.2)),
              const SizedBox(height: 14),
              _StepCard(number: 1, icon: Icons.print_outlined, text: tr('vitrine_qr_step1')),
              const SizedBox(height: 10),
              _StepCard(number: 2, icon: Icons.qr_code_scanner_rounded, text: tr('vitrine_qr_step2')),
              const SizedBox(height: 10),
              _StepCard(number: 3, icon: Icons.event_available_outlined, text: tr('vitrine_qr_step3')),
              const SizedBox(height: 20),

              Text(
                tr('vitrine_qr_note'),
                textAlign: TextAlign.center,
                style: vitrineTextStyle(size: 13, color: kVitrineMuted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ───────────── Aperçu de l'affiche A5 ─────────────
/// Reproduit l'affiche vitrine A5 (148 × 210 mm) à l'échelle de la place
/// disponible. Les textes de l'affiche sont fixes : français et arabe.
class VitrinePosterPreview extends StatelessWidget {
  const VitrinePosterPreview({
    super.key,
    required this.salonName,
    required this.qr,
    this.logo,
    this.initials,
  });

  final String salonName;
  final ImageProvider? logo;
  final String? initials;
  final Widget qr;

  static const double _w = 559;
  static const double _h = 794;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: _w / _h,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          boxShadow: const [BoxShadow(color: Color(0x2E2E3A28), blurRadius: 20, offset: Offset(0, 6))],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: FittedBox(
            fit: BoxFit.contain,
            child: SizedBox(
              width: _w,
              height: _h,
              // L'affiche garde sa mise en page quelle que soit la langue de l'app.
              child: Directionality(textDirection: TextDirection.ltr, child: _poster()),
            ),
          ),
        ),
      ),
    );
  }

  Widget _poster() {
    return ColoredBox(
      color: kVitrineCream,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(34, 26, 34, 22),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _logo(46),
                const SizedBox(width: 12),
                Flexible(
                  child: Text(
                    salonName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.playfairDisplay(fontSize: 24, fontWeight: FontWeight.w600, color: kVitrineDeep),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.bottomCenter,
              children: [
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 154),
                  padding: const EdgeInsets.fromLTRB(26, 22, 26, 96),
                  decoration: BoxDecoration(color: kVitrineDeep, borderRadius: BorderRadius.circular(28)),
                  child: Column(
                    children: [
                      Text(
                        'Pas de rendez-vous ? Scannez, on vous prévient quand c’est votre tour',
                        textAlign: TextAlign.center,
                        style: GoogleFonts.playfairDisplay(
                          fontSize: 27,
                          fontWeight: FontWeight.w600,
                          height: 1.22,
                          color: kVitrineCream,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'بدون موعد؟ امسحوا الرمز، ونخبركم عندما يحين دوركم',
                        textAlign: TextAlign.center,
                        textDirection: TextDirection.rtl,
                        style: GoogleFonts.notoNaskhArabic(
                          fontSize: 25,
                          fontWeight: FontWeight.w600,
                          height: 1.5,
                          color: kVitrineMint,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  width: 232,
                  height: 232,
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(26),
                    border: Border.all(color: kVitrineBorder),
                    boxShadow: const [BoxShadow(color: Color(0x242E3A28), blurRadius: 24, offset: Offset(0, 8))],
                  ),
                  // Taille imposée par le cadre (232 − 2 × 18) : un QrImageView
                  // dans un FittedBox n'a pas de taille et ne dessine rien.
                  child: SizedBox.expand(child: qr),
                ),
              ],
            ),
            const SizedBox(height: 22),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const [
                Expanded(child: _PosterStep(icon: Icons.qr_code_scanner_rounded, fr: '1. Scannez', ar: 'امسحوا الرمز')),
                SizedBox(width: 14),
                Expanded(child: _PosterStep(icon: Icons.checklist_rounded, fr: '2. Choisissez', ar: 'اختاروا')),
                SizedBox(width: 14),
                Expanded(
                  child: _PosterStep(
                    icon: Icons.chat_bubble_outline_rounded,
                    fr: '3. On vous prévient sur WhatsApp',
                    ar: 'نخبركم عبر واتساب',
                  ),
                ),
              ],
            ),
            const Spacer(),
            const Divider(height: 1, thickness: 1, color: kVitrineBorder),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(width: 10, height: 10, decoration: const BoxDecoration(color: kVitrineCta, shape: BoxShape.circle)),
                const SizedBox(width: 8),
                Text(
                  'Mon Salon',
                  style: GoogleFonts.playfairDisplay(fontSize: 16, fontWeight: FontWeight.w600, color: kVitrineDeep),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _logo(double size) {
    if (logo != null) {
      return ClipOval(child: Image(image: logo!, width: size, height: size, fit: BoxFit.cover));
    }
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: const BoxDecoration(color: kVitrineDeep, shape: BoxShape.circle),
      child: Text(
        initials ?? _initialsOf(salonName),
        style: GoogleFonts.playfairDisplay(fontSize: size * 0.4, fontWeight: FontWeight.w600, color: kVitrineCream),
      ),
    );
  }

  static String _initialsOf(String name) {
    final words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).take(2);
    return words.map((w) => w.characters.first.toUpperCase()).join();
  }
}

class _PosterStep extends StatelessWidget {
  const _PosterStep({required this.icon, required this.fr, required this.ar});

  final IconData icon;
  final String fr;
  final String ar;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          width: 50,
          height: 50,
          decoration: const BoxDecoration(color: kVitrineMint, shape: BoxShape.circle),
          child: Icon(icon, size: 26, color: kVitrineDeep),
        ),
        const SizedBox(height: 6),
        Text(
          fr,
          textAlign: TextAlign.center,
          style: GoogleFonts.plusJakartaSans(fontSize: 16, fontWeight: FontWeight.w700, height: 1.25, color: kVitrineDeep),
        ),
        const SizedBox(height: 6),
        Text(
          ar,
          textAlign: TextAlign.center,
          textDirection: TextDirection.rtl,
          style: GoogleFonts.notoKufiArabic(fontSize: 16, fontWeight: FontWeight.w600, height: 1.5, color: kVitrineDeep),
        ),
      ],
    );
  }
}

// ───────────── Composants de l'écran ─────────────
class _BackButton extends StatelessWidget {
  const _BackButton({required this.tooltip});

  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: kVitrineCard,
      shape: const CircleBorder(side: BorderSide(color: kVitrineBorder)),
      clipBehavior: Clip.antiAlias,
      child: IconButton(
        tooltip: tooltip,
        constraints: const BoxConstraints.tightFor(width: 44, height: 44),
        padding: EdgeInsets.zero,
        iconSize: 20,
        color: kVitrineDeep,
        // Icons.arrow_back se retourne automatiquement en RTL.
        icon: const Icon(Icons.arrow_back),
        onPressed: () => Navigator.of(context).maybePop(),
      ),
    );
  }
}

class _ButtonContent extends StatelessWidget {
  const _ButtonContent({required this.icon, required this.label, required this.loading, required this.color, required this.iconColor, required this.size});

  final IconData icon;
  final String label;
  final bool loading;
  final Color color;
  final Color iconColor;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (loading)
          SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: iconColor))
        else
          Icon(icon, size: 20, color: iconColor),
        const SizedBox(width: 10),
        Flexible(
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: vitrineTextStyle(size: size, weight: FontWeight.w600, color: color, height: 1.25),
          ),
        ),
      ],
    );
  }
}

class _PrimaryButton extends StatelessWidget {
  const _PrimaryButton({required this.icon, required this.label, required this.loading, required this.onPressed});

  final IconData icon;
  final String label;
  final bool loading;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: kVitrineCta,
        disabledBackgroundColor: kVitrineCta.withValues(alpha: loading ? 1 : 0.4),
        minimumSize: const Size.fromHeight(58),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        shape: const StadiumBorder(),
      ),
      child: _ButtonContent(icon: icon, label: label, loading: loading, color: Colors.white, iconColor: Colors.white, size: 16),
    );
  }
}

class _SecondaryButton extends StatelessWidget {
  const _SecondaryButton({required this.icon, required this.label, required this.loading, required this.onPressed});

  final IconData icon;
  final String label;
  final bool loading;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null || loading;
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        backgroundColor: kVitrineCard,
        disabledBackgroundColor: kVitrineCard,
        side: const BorderSide(color: kVitrineBorder, width: 1.5),
        minimumSize: const Size.fromHeight(54),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        shape: const StadiumBorder(),
      ),
      child: Opacity(
        opacity: enabled ? 1 : 0.4,
        child: _ButtonContent(icon: icon, label: label, loading: loading, color: kVitrineDeep, iconColor: kVitrineCta, size: 15),
      ),
    );
  }
}

class _StepCard extends StatelessWidget {
  const _StepCard({required this.number, required this.icon, required this.text});

  final int number;
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: kVitrineCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: kVitrineBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: const BoxDecoration(color: kVitrineMint, shape: BoxShape.circle),
            child: Icon(icon, size: 24, color: kVitrineDeep),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('$number', style: vitrineTextStyle(size: 12, weight: FontWeight.w700, color: kVitrineCta, height: 1.3)),
                const SizedBox(height: 2),
                Text(text, style: vitrineTextStyle(size: 14)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ───────────── Branchement sur le salon ─────────────
/// Écran ouvert depuis le menu « QR code vitrine ».
class OwnerVitrineQrPage extends ConsumerStatefulWidget {
  const OwnerVitrineQrPage({super.key});

  @override
  ConsumerState<OwnerVitrineQrPage> createState() => _OwnerVitrineQrPageState();
}

class _OwnerVitrineQrPageState extends ConsumerState<OwnerVitrineQrPage> {
  final _posterKey = GlobalKey();

  /// Lien imprimé dans le QR code : l'id du salon ne change jamais
  /// (le slug, lui, peut changer).
  static String vitrineUrl(String salonId) => '$kSiteOrigin/v/$salonId';

  String _tr(String key) {
    final v = AppLocalizations.of(context)?.tr(key);
    return (v == null || v == key) ? (kVitrineQrDefaultStrings[key] ?? key) : v;
  }

  /// Fichier en mémoire : partage sur mobile, téléchargement sur le
  /// tableau de bord web (repli de share_plus quand le partage n'existe pas).
  Future<void> _shareBytes(Uint8List bytes, String name, String mime) async {
    final box = context.findRenderObject() as RenderBox?;
    await Share.shareXFiles(
      [XFile.fromData(bytes, name: name, mimeType: mime)],
      fileNameOverrides: [name],
      sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size,
    );
  }

  void _error() {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_tr('vitrine_qr_error'))));
  }

  /// Affiche A5 en PDF : l'aperçu est rendu en image haute définition
  /// (environ 300 dpi) puis posé pleine page.
  Future<void> _downloadPdf(String salonId) async {
    try {
      final boundary = _posterKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) return _error();
      final ratio = 1748 / boundary.size.width; // A5 = 148 mm ≈ 1748 px à 300 dpi
      final image = await boundary.toImage(pixelRatio: ratio);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) return _error();
      final doc = pw.Document();
      final img = pw.MemoryImage(bytes.buffer.asUint8List());
      doc.addPage(pw.Page(
        pageFormat: PdfPageFormat.a5,
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Image(img, fit: pw.BoxFit.cover),
      ));
      await _shareBytes(await doc.save(), 'affiche-vitrine.pdf', 'application/pdf');
    } catch (e) {
      debugPrint('vitrine pdf error: $e');
      _error();
    }
  }

  /// QR code seul, 1024 px, fond blanc avec marge.
  Future<void> _downloadPng(String salonId) async {
    try {
      final painter = QrPainter(
        data: vitrineUrl(salonId),
        version: QrVersions.auto,
        errorCorrectionLevel: QrErrorCorrectLevel.M,
        eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: kVitrineDeep),
        dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: kVitrineDeep),
      );
      const size = 1024.0, margin = 64.0;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawRect(const Rect.fromLTWH(0, 0, size + 2 * margin, size + 2 * margin), Paint()..color = Colors.white);
      canvas.translate(margin, margin);
      painter.paint(canvas, const Size(size, size));
      final image = await recorder.endRecording().toImage((size + 2 * margin).toInt(), (size + 2 * margin).toInt());
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) return _error();
      await _shareBytes(bytes.buffer.asUint8List(), 'qr-vitrine.png', 'image/png');
    } catch (e) {
      debugPrint('vitrine png error: $e');
      _error();
    }
  }

  Future<void> _share(String salonId, String salonName) async {
    final box = context.findRenderObject() as RenderBox?;
    await Share.share(
      _tr('vitrine_qr_share_text').replaceAll('{salon}', salonName).replaceAll('{url}', vitrineUrl(salonId)),
      sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size,
    );
  }

  Future<void> _openClientPage(String salonId) async {
    final ok = await launchUrl(Uri.parse(vitrineUrl(salonId)), mode: LaunchMode.externalApplication);
    if (!ok) _error();
  }

  @override
  Widget build(BuildContext context) {
    final salon = ref.watch(ownerSalonProvider).valueOrNull;
    if (salon == null) {
      return const Scaffold(
        backgroundColor: kVitrineCream,
        body: Center(child: CircularProgressIndicator(color: kVitrineCta)),
      );
    }
    final logo = (salon.logoUrl ?? '').isNotEmpty ? NetworkImage(salon.logoUrl!) : null;
    return OwnerVitrineQrScreen(
      salonName: salon.name,
      salonLogo: logo,
      posterKey: _posterKey,
      qr: QrImageView(
        data: vitrineUrl(salon.id),
        version: QrVersions.auto,
        padding: EdgeInsets.zero,
        errorCorrectionLevel: QrErrorCorrectLevel.M,
        eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: kVitrineDeep),
        dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: kVitrineDeep),
      ),
      tr: _tr,
      onDownloadPdf: () => _downloadPdf(salon.id),
      onDownloadPng: () => _downloadPng(salon.id),
      onShare: () => _share(salon.id, salon.name),
      onOpenClientPage: () => _openClientPage(salon.id),
    );
  }
}
