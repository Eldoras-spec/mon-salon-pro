// Mon Salon Pro — écran « Guide » (chat d'aide : mode d'emploi de l'app).
// Interface : code Claude Design (version finale 2a : option B + réponses façon C).
// Branchement : OwnerGuidePage (bas du fichier) → Cloud Function guideChat.
// Les textes viennent des clés guide_* des fichiers assets/lang ; le français
// de kGuideStrings sert de repli.

import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/app_localizations.dart';
import '../widgets/free_limit.dart' show kMonSalonWhatsapp;

// ───────────── Couleurs ─────────────
const Color kGuideCream = Color(0xFFF5F1EA);
const Color kGuideCard = Color(0xFFFFFFFF);
const Color kGuideBorder = Color(0xFFE4DED3);
const Color kGuideCta = Color(0xFF558148);
const Color kGuideCtaPressed = Color(0xFF4A7240);
const Color kGuideDeep = Color(0xFF2E3A28);
const Color kGuideTitle = Color(0xFF3A4A33);
const Color kGuideMint = Color(0xFFBFE0AE);
const Color kGuideMintSoft = Color(0xFFEDF5E7);
const Color kGuideMuted = Color(0xFF5E6557);
const Color kGuideHint = Color(0xFF6B7164);
const Color kGuideOnDeep = Color(0xFFF5F1EA);
const Color kGuideOnDeepMuted = Color(0xFFD9E4D2);
const Color kGuideError = Color(0xFF8F3A22);
const Color kGuideErrorBg = Color(0xFFF6E4DC);

// ───────────── Polices ─────────────
TextStyle guideTitleStyle({double size = 24, Color color = kGuideTitle, double height = 1.2, FontWeight weight = FontWeight.w600}) {
  return GoogleFonts.playfairDisplay(fontSize: size, fontWeight: weight, height: height, color: color)
      .copyWith(fontFamilyFallback: [GoogleFonts.notoNaskhArabic().fontFamily!]);
}

TextStyle guideTextStyle({double size = 15, FontWeight weight = FontWeight.w400, Color color = kGuideDeep, double height = 1.5}) {
  return GoogleFonts.plusJakartaSans(fontSize: size, fontWeight: weight, height: height, color: color)
      .copyWith(fontFamilyFallback: [GoogleFonts.notoKufiArabic().fontFamily!]);
}

// ───────────── Chaînes ─────────────
// À recopier dans les fichiers de traduction de l'app. Le français sert de
// repli tant que tr() n'est pas branché.
const Map<String, Map<String, String>> kGuideStrings = {
  'fr': {
    'guide_profile_row_title': 'Guide',
    'guide_profile_row_subtitle': 'Une question sur l’app ? Je vous explique.',
    'guide_title': 'Guide',
    'guide_back': 'Retour',
    'guide_welcome': 'Bonjour. Je suis le Guide de Mon Salon. Posez-moi une question sur l’app, je vous explique comment faire.',
    'guide_suggestions_title': 'Questions fréquentes',
    'guide_suggestion_card_payment': 'Comment activer le paiement par carte ?',
    'guide_suggestion_add_staff': 'Comment ajouter une employée ?',
    'guide_suggestion_hours': 'Comment changer mes horaires ?',
    'guide_suggestion_qr': 'À quoi sert le QR code vitrine ?',
    'guide_suggestion_promo': 'Comment créer une promo ?',
    'guide_suggestion_subscription': 'Comment gérer mon abonnement ?',
    'guide_input_hint': 'Écrire une question…',
    'guide_send': 'Envoyer',
    'guide_typing': 'Le Guide écrit…',
    'guide_limit_title': 'Limite du jour atteinte',
    'guide_limit_text': 'Vous avez envoyé 100 messages aujourd’hui. Le Guide sera de nouveau disponible demain. D’ici là, écrivez-nous sur WhatsApp.',
    'guide_whatsapp': 'Écrire sur WhatsApp',
    'guide_unknown': 'Je ne sais pas répondre à cette question. L’équipe Mon Salon pourra vous aider sur WhatsApp.',
    'guide_offline': 'Pas de connexion internet',
    'guide_not_sent': 'Message non envoyé',
    'guide_retry': 'Réessayer',
  },
  'en': {
    'guide_profile_row_title': 'Guide',
    'guide_profile_row_subtitle': 'A question about the app? I’ll explain.',
    'guide_title': 'Guide',
    'guide_back': 'Back',
    'guide_welcome': 'Hello. I’m the Mon Salon Guide. Ask me a question about the app and I’ll explain how to do it.',
    'guide_suggestions_title': 'Common questions',
    'guide_suggestion_card_payment': 'How do I turn on card payments?',
    'guide_suggestion_add_staff': 'How do I add a staff member?',
    'guide_suggestion_hours': 'How do I change my opening hours?',
    'guide_suggestion_qr': 'What is the window QR code for?',
    'guide_suggestion_promo': 'How do I create a promotion?',
    'guide_suggestion_subscription': 'How do I manage my subscription?',
    'guide_input_hint': 'Type a question…',
    'guide_send': 'Send',
    'guide_typing': 'The Guide is typing…',
    'guide_limit_title': 'Daily limit reached',
    'guide_limit_text': 'You have sent 100 messages today. The Guide will be available again tomorrow. Until then, message us on WhatsApp.',
    'guide_whatsapp': 'Message us on WhatsApp',
    'guide_unknown': 'I don’t know how to answer that question. The Mon Salon team can help you on WhatsApp.',
    'guide_offline': 'No internet connection',
    'guide_not_sent': 'Message not sent',
    'guide_retry': 'Try again',
  },
  'es': {
    'guide_profile_row_title': 'Guía',
    'guide_profile_row_subtitle': '¿Una pregunta sobre la app? Se lo explico.',
    'guide_title': 'Guía',
    'guide_back': 'Volver',
    'guide_welcome': 'Hola. Soy la Guía de Mon Salon. Hágame una pregunta sobre la app y le explico cómo hacerlo.',
    'guide_suggestions_title': 'Preguntas frecuentes',
    'guide_suggestion_card_payment': '¿Cómo activo el pago con tarjeta?',
    'guide_suggestion_add_staff': '¿Cómo añado una empleada?',
    'guide_suggestion_hours': '¿Cómo cambio mis horarios?',
    'guide_suggestion_qr': '¿Para qué sirve el código QR de escaparate?',
    'guide_suggestion_promo': '¿Cómo creo una promoción?',
    'guide_suggestion_subscription': '¿Cómo gestiono mi suscripción?',
    'guide_input_hint': 'Escriba una pregunta…',
    'guide_send': 'Enviar',
    'guide_typing': 'La Guía está escribiendo…',
    'guide_limit_title': 'Límite del día alcanzado',
    'guide_limit_text': 'Ha enviado 100 mensajes hoy. La Guía volverá a estar disponible mañana. Mientras tanto, escríbanos por WhatsApp.',
    'guide_whatsapp': 'Escribir por WhatsApp',
    'guide_unknown': 'No sé responder a esa pregunta. El equipo de Mon Salon podrá ayudarle por WhatsApp.',
    'guide_offline': 'Sin conexión a internet',
    'guide_not_sent': 'Mensaje no enviado',
    'guide_retry': 'Reintentar',
  },
  'ar': {
    'guide_profile_row_title': 'الدليل',
    'guide_profile_row_subtitle': 'سؤال عن التطبيق؟ أشرح لكم.',
    'guide_title': 'الدليل',
    'guide_back': 'رجوع',
    'guide_welcome': 'مرحبًا. أنا دليل Mon Salon. اطرحوا عليّ سؤالًا عن التطبيق وسأشرح لكم الطريقة.',
    'guide_suggestions_title': 'أسئلة شائعة',
    'guide_suggestion_card_payment': 'كيف أفعّل الدفع بالبطاقة؟',
    'guide_suggestion_add_staff': 'كيف أضيف موظفة؟',
    'guide_suggestion_hours': 'كيف أغيّر أوقات العمل؟',
    'guide_suggestion_qr': 'ما فائدة رمز QR للواجهة؟',
    'guide_suggestion_promo': 'كيف أنشئ عرضًا ترويجيًا؟',
    'guide_suggestion_subscription': 'كيف أدير اشتراكي؟',
    'guide_input_hint': 'اكتبوا سؤالًا…',
    'guide_send': 'إرسال',
    'guide_typing': 'الدليل يكتب…',
    'guide_limit_title': 'تم بلوغ حدّ اليوم',
    'guide_limit_text': 'أرسلتم 100 رسالة اليوم. سيعود الدليل متاحًا غدًا. في انتظار ذلك، راسلونا عبر واتساب.',
    'guide_whatsapp': 'راسلونا عبر واتساب',
    'guide_unknown': 'لا أعرف الإجابة عن هذا السؤال. فريق Mon Salon يمكنه مساعدتكم عبر واتساب.',
    'guide_offline': 'لا يوجد اتصال بالإنترنت',
    'guide_not_sent': 'لم تُرسل الرسالة',
    'guide_retry': 'إعادة المحاولة',
  },
};

String _defaultTr(String key) => kGuideStrings['fr']![key] ?? key;

// ───────────── Modèle ─────────────
/// Levée par onAsk quand la limite quotidienne (100 messages) est atteinte.
class GuideLimitReachedException implements Exception {
  const GuideLimitReachedException();
}

/// Réponse du Guide. Le texte accepte **gras** (noms de boutons, d'onglets).
class GuideReply {
  const GuideReply({this.intro, this.path = const [], this.steps = const [], this.outro, this.unknown = false});

  /// Le Guide ne sait pas répondre : affiche guide.unknown + bouton WhatsApp.
  const GuideReply.unknown() : this(unknown: true);

  final String? intro;

  /// Fil d'Ariane, ex. ['Profil', 'Paiements par carte', 'Activer'].
  final List<String> path;

  /// Étapes numérotées, dans l'ordre.
  final List<String> steps;
  final String? outro;
  final bool unknown;
}

class GuideSuggestion {
  const GuideSuggestion(this.labelKey, this.icon);
  final String labelKey;
  final IconData icon;
}

const List<GuideSuggestion> kGuideDefaultSuggestions = [
  GuideSuggestion('guide_suggestion_card_payment', Icons.credit_card_outlined),
  GuideSuggestion('guide_suggestion_add_staff', Icons.person_add_alt_1_outlined),
  GuideSuggestion('guide_suggestion_hours', Icons.schedule_rounded),
  GuideSuggestion('guide_suggestion_qr', Icons.qr_code_2_rounded),
  GuideSuggestion('guide_suggestion_promo', Icons.local_offer_outlined),
  GuideSuggestion('guide_suggestion_subscription', Icons.star_outline_rounded),
];

class _Msg {
  _Msg.owner(this.text) : reply = null;
  _Msg.guide(GuideReply this.reply) : text = null;
  final String? text;
  final GuideReply? reply;
  bool failed = false;
  bool get isOwner => reply == null;
}

// ───────────── Écran Guide ─────────────
class OwnerGuideScreen extends StatefulWidget {
  const OwnerGuideScreen({
    super.key,
    required this.onAsk,
    required this.onOpenWhatsApp,
    this.suggestions = kGuideDefaultSuggestions,
    this.initialLimitReached = false,
    this.whatsAppIcon = Icons.chat_bubble_outline_rounded,
    this.tr = _defaultTr,
  });

  /// Envoie la question au backend et renvoie la réponse du Guide.
  final Future<GuideReply> Function(String question) onAsk;

  /// Ouvre le WhatsApp de Mon Salon.
  final FutureOr<void> Function() onOpenWhatsApp;

  final List<GuideSuggestion> suggestions;

  /// true si la limite du jour est déjà atteinte à l'ouverture.
  final bool initialLimitReached;

  /// Remplacez par l'icône WhatsApp de votre jeu d'icônes si vous en avez une.
  final IconData whatsAppIcon;

  /// Traduction : reçoit une clé « guide.* » et renvoie le texte.
  final String Function(String key) tr;

  @override
  State<OwnerGuideScreen> createState() => _OwnerGuideScreenState();
}

class _OwnerGuideScreenState extends State<OwnerGuideScreen> {
  final List<_Msg> _messages = [];
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  bool _typing = false;
  bool _offline = false;
  late bool _limit = widget.initialLimitReached;

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    });
  }

  void _submit(String raw) {
    final text = raw.trim();
    if (text.isEmpty || _typing || _limit) return;
    _input.clear();
    final msg = _Msg.owner(text);
    setState(() => _messages.add(msg));
    _ask(msg);
  }

  Future<void> _ask(_Msg msg) async {
    if (_typing || _limit) return;
    setState(() {
      msg.failed = false;
      _offline = false;
      _typing = true;
    });
    _scrollToEnd();
    try {
      final reply = await widget.onAsk(msg.text!);
      if (!mounted) return;
      setState(() => _messages.add(_Msg.guide(reply)));
    } on GuideLimitReachedException {
      if (!mounted) return;
      setState(() => _limit = true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        msg.failed = true;
        _offline = true;
      });
    } finally {
      if (mounted) setState(() => _typing = false);
      _scrollToEnd();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tr = widget.tr;
    final empty = _messages.isEmpty;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: kGuideCream,
        body: Column(
          children: [
            _Header(tr: tr, welcome: empty ? tr('guide_welcome') : null),
            if (_offline)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: _OfflinePill(label: tr('guide_offline')),
              ),
            Expanded(
              child: ListView(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
                children: empty ? _buildEmpty(tr) : _buildThread(tr),
              ),
            ),
            if (_limit)
              _LimitSheet(tr: tr, icon: widget.whatsAppIcon, onWhatsApp: widget.onOpenWhatsApp)
            else
              _InputBar(controller: _input, hint: tr('guide_input_hint'), sendLabel: tr('guide_send'), enabled: !_typing, onSubmit: _submit),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildEmpty(String Function(String) tr) {
    return [
      Padding(
        padding: const EdgeInsetsDirectional.only(start: 4, top: 2, bottom: 12),
        child: Text(tr('guide_suggestions_title'), style: guideTextStyle(size: 12.5, weight: FontWeight.w700, color: kGuideMuted)),
      ),
      LayoutBuilder(
        builder: (context, c) {
          final w = (c.maxWidth - 10) / 2;
          return Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final s in widget.suggestions)
                SizedBox(width: w, child: _SuggestionCard(icon: s.icon, label: tr(s.labelKey), onTap: () => _submit(tr(s.labelKey)))),
            ],
          );
        },
      ),
    ];
  }

  List<Widget> _buildThread(String Function(String) tr) {
    final out = <Widget>[];
    for (final m in _messages) {
      if (m.isOwner) {
        out.add(_OwnerBubble(text: m.text!, failed: m.failed));
        if (m.failed) {
          out.add(const SizedBox(height: 8));
          out.add(Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Text(tr('guide_not_sent'), style: guideTextStyle(size: 13, weight: FontWeight.w600, color: kGuideError)),
          ));
          out.add(const SizedBox(height: 8));
          out.add(Align(
            alignment: AlignmentDirectional.centerEnd,
            child: _RetryButton(label: tr('guide_retry'), onTap: () => _ask(m)),
          ));
        }
      } else {
        out.add(Padding(
          padding: const EdgeInsetsDirectional.only(start: 4, top: 6, bottom: 8),
          child: Text(tr('guide_title'), style: guideTextStyle(size: 12.5, weight: FontWeight.w700, color: kGuideCta)),
        ));
        final r = m.reply!;
        if (r.unknown) {
          out.add(Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(tr('guide_unknown'), style: guideTextStyle()),
          ));
          out.add(const SizedBox(height: 14));
          out.add(_WhatsAppButton(label: tr('guide_whatsapp'), icon: widget.whatsAppIcon, outlined: true, onTap: widget.onOpenWhatsApp));
        } else {
          out.add(_AnswerCard(reply: r));
        }
      }
      out.add(const SizedBox(height: 12));
    }
    if (_typing) out.add(_TypingRow(label: tr('guide_typing')));
    return out;
  }
}

// ───────────── En-tête ─────────────
class _Header extends StatelessWidget {
  const _Header({required this.tr, this.welcome});
  final String Function(String) tr;
  final String? welcome;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: kGuideDeep,
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(28)),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Tooltip(
                    message: tr('guide_back'),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () => Navigator.of(context).maybePop(),
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: kGuideOnDeep.withValues(alpha: .3))),
                        child: const Icon(Icons.arrow_back_rounded, size: 20, color: kGuideOnDeep),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Container(
                    width: 40,
                    height: 40,
                    decoration: const BoxDecoration(color: kGuideMint, shape: BoxShape.circle),
                    child: const Icon(Icons.menu_book_outlined, size: 21, color: kGuideDeep),
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: Text(tr('guide_title'), style: guideTitleStyle(color: kGuideOnDeep))),
                ],
              ),
              if (welcome != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 20, 4, 6),
                  child: Text(welcome!, style: guideTitleStyle(size: 21, height: 1.35, weight: FontWeight.w500, color: kGuideOnDeep)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ───────────── Suggestions ─────────────
class _SuggestionCard extends StatelessWidget {
  const _SuggestionCard({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: kGuideCard,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: const BorderSide(color: kGuideBorder)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 118),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: const BoxDecoration(color: kGuideMintSoft, shape: BoxShape.circle),
                  child: Icon(icon, size: 19, color: kGuideCta),
                ),
                const SizedBox(height: 10),
                Text(label, style: guideTextStyle(size: 14, weight: FontWeight.w500, height: 1.35)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ───────────── Bulles et réponses ─────────────
class _OwnerBubble extends StatelessWidget {
  const _OwnerBubble({required this.text, required this.failed});
  final String text;
  final bool failed;

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadiusDirectional.only(
      topStart: Radius.circular(20),
      topEnd: Radius.circular(6),
      bottomStart: Radius.circular(20),
      bottomEnd: Radius.circular(20),
    );
    return Align(
      alignment: AlignmentDirectional.centerEnd,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * .74),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: failed ? kGuideCream : kGuideMint,
            borderRadius: radius,
            border: failed ? Border.all(color: kGuideError, width: 1.5) : null,
          ),
          child: Text(text, style: guideTextStyle(weight: FontWeight.w500, height: 1.45)),
        ),
      ),
    );
  }
}

/// Fiche de réponse : fil d'Ariane, intro, étapes reliées, conclusion.
class _AnswerCard extends StatelessWidget {
  const _AnswerCard({required this.reply});
  final GuideReply reply;

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final base = guideTextStyle();
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: kGuideCard, borderRadius: BorderRadius.circular(20), border: Border.all(color: kGuideBorder)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (reply.path.isNotEmpty)
            Container(
              color: kGuideMintSoft,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Wrap(
                spacing: 6,
                runSpacing: 2,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (var i = 0; i < reply.path.length; i++) ...[
                    Text(reply.path[i], style: guideTextStyle(size: 12.5, weight: FontWeight.w700, color: kGuideTitle)),
                    if (i < reply.path.length - 1)
                      Text(rtl ? '‹' : '›', style: guideTextStyle(size: 12.5, weight: FontWeight.w700, color: kGuideCta)),
                  ],
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (reply.intro != null) Text.rich(_bold(reply.intro!, base)),
                if (reply.steps.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Column(
                      children: [
                        for (var i = 0; i < reply.steps.length; i++)
                          _StepRow(number: i + 1, text: reply.steps[i], last: i == reply.steps.length - 1),
                      ],
                    ),
                  ),
                if (reply.outro != null) Text.rich(_bold(reply.outro!, base)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({required this.number, required this.text, required this.last});
  final int number;
  final String text;
  final bool last;

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 28,
            child: Column(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(color: kGuideDeep, shape: BoxShape.circle),
                  child: Text('$number', style: guideTextStyle(size: 13, weight: FontWeight.w700, color: kGuideOnDeep, height: 1)),
                ),
                if (!last) Expanded(child: Container(width: 2, color: kGuideMint)),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(top: 2, bottom: last ? 0 : 14),
              child: Text.rich(_bold(text, guideTextStyle())),
            ),
          ),
        ],
      ),
    );
  }
}

/// Convertit **gras** en TextSpan.
TextSpan _bold(String text, TextStyle base) {
  final parts = text.split('**');
  return TextSpan(
    style: base,
    children: [
      for (var i = 0; i < parts.length; i++)
        TextSpan(text: parts[i], style: i.isOdd ? const TextStyle(fontWeight: FontWeight.w700) : null),
    ],
  );
}

class _TypingRow extends StatefulWidget {
  const _TypingRow({required this.label});
  final String label;

  @override
  State<_TypingRow> createState() => _TypingRowState();
}

class _TypingRowState extends State<_TypingRow> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 4, top: 4),
      child: Row(
        children: [
          AnimatedBuilder(
            animation: _c,
            builder: (context, _) => Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < 3; i++)
                  Container(
                    width: 6,
                    height: 6,
                    margin: const EdgeInsetsDirectional.only(end: 4),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: kGuideCta.withValues(alpha: .3 + .7 * (1 - ((_c.value * 3 - i) % 3) / 3)),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 4),
          Flexible(child: Text(widget.label, style: guideTextStyle(size: 13, color: kGuideMuted))),
        ],
      ),
    );
  }
}

// ───────────── Erreur / hors connexion ─────────────
class _OfflinePill extends StatelessWidget {
  const _OfflinePill({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(color: kGuideErrorBg, borderRadius: BorderRadius.circular(20)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.wifi_off_rounded, size: 17, color: kGuideError),
          const SizedBox(width: 8),
          Flexible(child: Text(label, style: guideTextStyle(size: 13, weight: FontWeight.w600, color: kGuideError, height: 1.3))),
        ],
      ),
    );
  }
}

class _RetryButton extends StatelessWidget {
  const _RetryButton({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      onPressed: onTap,
      icon: const Icon(Icons.refresh_rounded, size: 18),
      label: Text(label),
      style: FilledButton.styleFrom(
        backgroundColor: kGuideCta,
        foregroundColor: Colors.white,
        minimumSize: const Size(0, 46),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        shape: const StadiumBorder(),
        textStyle: guideTextStyle(size: 14.5, weight: FontWeight.w600, height: 1.2),
      ),
    );
  }
}

// ───────────── WhatsApp / limite ─────────────
class _WhatsAppButton extends StatelessWidget {
  const _WhatsAppButton({required this.label, required this.icon, required this.onTap, this.outlined = false});
  final String label;
  final IconData icon;
  final FutureOr<void> Function() onTap;
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    final text = guideTextStyle(size: 15.5, weight: FontWeight.w600, height: 1.2);
    if (outlined) {
      return OutlinedButton.icon(
        onPressed: () => onTap(),
        icon: Icon(icon, size: 20, color: kGuideCta),
        label: Text(label),
        style: OutlinedButton.styleFrom(
          backgroundColor: kGuideCard,
          foregroundColor: kGuideDeep,
          minimumSize: const Size.fromHeight(54),
          side: const BorderSide(color: kGuideCta, width: 1.5),
          shape: const StadiumBorder(),
          textStyle: text,
        ),
      );
    }
    return FilledButton.icon(
      onPressed: () => onTap(),
      icon: Icon(icon, size: 20),
      label: Text(label),
      style: FilledButton.styleFrom(
        backgroundColor: kGuideCta,
        foregroundColor: Colors.white,
        minimumSize: const Size.fromHeight(54),
        shape: const StadiumBorder(),
        textStyle: text,
      ),
    );
  }
}

class _LimitSheet extends StatelessWidget {
  const _LimitSheet({required this.tr, required this.icon, required this.onWhatsApp});
  final String Function(String) tr;
  final IconData icon;
  final FutureOr<void> Function() onWhatsApp;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: kGuideDeep,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 22, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(tr('guide_limit_title'), style: guideTitleStyle(size: 21, color: kGuideOnDeep)),
              const SizedBox(height: 8),
              Text(tr('guide_limit_text'), style: guideTextStyle(size: 14.5, color: kGuideOnDeepMuted)),
              const SizedBox(height: 16),
              _WhatsAppButton(label: tr('guide_whatsapp'), icon: icon, onTap: onWhatsApp),
            ],
          ),
        ),
      ),
    );
  }
}

// ───────────── Saisie ─────────────
class _InputBar extends StatelessWidget {
  const _InputBar({required this.controller, required this.hint, required this.sendLabel, required this.enabled, required this.onSubmit});
  final TextEditingController controller;
  final String hint;
  final String sendLabel;
  final bool enabled;
  final ValueChanged<String> onSubmit;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 18),
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsetsDirectional.only(start: 20, end: 6),
          decoration: BoxDecoration(color: kGuideCard, borderRadius: BorderRadius.circular(28), border: Border.all(color: kGuideBorder)),
          child: Row(
            children: [
              Expanded(
                child: TextField(
 inputFormatters: [LengthLimitingTextInputFormatter(2000)],
                  controller: controller,
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.send,
                  onSubmitted: onSubmit,
                  style: guideTextStyle(height: 1.4),
                  cursorColor: kGuideCta,
                  decoration: InputDecoration(
                    // Neutralise le cadre du thème de l'app (la pilule fait le cadre).
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                    contentPadding: const EdgeInsets.symmetric(vertical: 10),
                    isDense: true,
                    hintText: hint,
                    hintStyle: guideTextStyle(color: kGuideHint, height: 1.4),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Tooltip(
                message: sendLabel,
                child: Material(
                  color: enabled ? kGuideDeep : const Color(0xFFB9B7AC),
                  shape: const CircleBorder(),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: enabled ? () => onSubmit(controller.text) : null,
                    child: const SizedBox(
                      width: 44,
                      height: 44,
                      child: Icon(Icons.arrow_forward_rounded, size: 20, color: kGuideOnDeep),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ───────────── Branchement (app) ─────────────
/// Écran Guide branché sur la Cloud Function `guideChat` (Gemini, 100
/// messages par jour). Ouvert depuis la ligne « Guide » de l'écran Profil.
class OwnerGuidePage extends StatefulWidget {
  const OwnerGuidePage({super.key});

  @override
  State<OwnerGuidePage> createState() => _OwnerGuidePageState();
}

class _OwnerGuidePageState extends State<OwnerGuidePage> {
  /// Historique envoyé au serveur (questions abouties + réponses), pour que
  /// le Guide comprenne les questions de suite (« et pour une employée ? »).
  final List<Map<String, String>> _history = [];

  String _tr(String key) {
    final v = AppLocalizations.of(context)?.tr(key);
    return (v == null || v == key) ? (kGuideStrings['fr']![key] ?? key) : v;
  }

  String get _lang {
    final code = Localizations.localeOf(context).languageCode;
    return const ['fr', 'en', 'es', 'ar'].contains(code) ? code : 'fr';
  }

  Future<GuideReply> _ask(String question) async {
    final messages = [..._history, {'role': 'user', 'text': question}];
    final res = await FirebaseFunctions.instance
        .httpsCallable('guideChat', options: HttpsCallableOptions(timeout: const Duration(seconds: 60)))
        .call<Map<String, dynamic>>({'messages': messages, 'lang': _lang});
    final data = Map<String, dynamic>.from(res.data);
    if (data['ok'] != true) {
      if (data['error'] == 'limit') throw const GuideLimitReachedException();
      throw Exception('guideChat: ${data['error']}');
    }
    final a = Map<String, dynamic>.from(data['answer'] as Map);
    List<String> list(Object? v) => (v as List? ?? const []).map((e) => '$e').where((e) => e.trim().isNotEmpty).toList();
    String? text(Object? v) {
      final t = (v ?? '').toString().trim();
      return t.isEmpty ? null : t;
    }

    final known = a['known'] != false;
    final reply = known
        ? GuideReply(intro: text(a['intro']), path: list(a['path']), steps: list(a['steps']), outro: text(a['outro']))
        : const GuideReply.unknown();

    // Version texte de la réponse pour l'historique.
    final flat = known
        ? [
            if (reply.path.isNotEmpty) reply.path.join(' > '),
            if (reply.intro != null) reply.intro!,
            for (var i = 0; i < reply.steps.length; i++) '${i + 1}. ${reply.steps[i]}',
            if (reply.outro != null) reply.outro!,
          ].join('\n')
        : (text(a['intro']) ?? '-');
    _history
      ..add({'role': 'user', 'text': question})
      ..add({'role': 'guide', 'text': flat});
    if (_history.length > 12) _history.removeRange(0, _history.length - 12);
    return reply;
  }

  Future<void> _openWhatsApp() async {
    await launchUrl(Uri.parse('https://wa.me/$kMonSalonWhatsapp'), mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    return OwnerGuideScreen(
      onAsk: _ask,
      onOpenWhatsApp: _openWhatsApp,
      whatsAppIcon: FontAwesomeIcons.whatsapp.data,
      tr: _tr,
    );
  }
}
