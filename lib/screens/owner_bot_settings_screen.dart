import 'package:flutter/foundation.dart' show kIsWeb;
import 'dart:io' show Platform;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../providers/owner_providers.dart';
import '../services/notification_service.dart';
import '../services/app_localizations.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../widgets/bot_quota_card.dart';
import '../widgets/ds/desktop.dart';
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';
import 'owner_promotions_screen.dart';
import 'owner_subscription_screen.dart';

/// Owner-facing config screen for the WhatsApp Zayna bot. Available
/// from `Profil → Assistant BOT` for Business-plan owners.
///
/// Streams `salons/{id}` for status + botConfig, and the
/// `salons/{id}/botKnowledge` subcollection for the learned FAQ.
///
/// Mutations write back to `salons/{id}.botConfig.*` directly (rules
/// allow owner-only updates on their own salon doc).
/// Exposed at top level so the `_BusinessGate` upsell + the header
/// help-icon both open the same sheet without duplicating the
/// ~180-line capability content.
void showZaynaCapabilitiesSheet(BuildContext context) {
  final l = AppLocalizations.of(context);
  showAdaptiveSheet<void>(
    context,
    title: l?.tr('bot_settings.help_title') ?? 'Comment fonctionne Zayna ?',
    builder: (sheetCtx) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l?.tr('bot_settings.help_subtitle') ??
              'Vue d\'ensemble des capacités de votre assistante WhatsApp.',
          style: AppText.body(13, c: AppColors.textMuted, h: 1.4),
        ),
        const SizedBox(height: 18),
        _helpSection(
          Icons.event_available_rounded,
          (AppColors.greenSoft, AppColors.greenOk),
          l?.tr('bot_settings.help_book_title') ?? 'Réservation automatique',
          l?.tr('bot_settings.help_book_body') ??
              'Quand un client écrit "je veux un balayage demain", Zayna lit la disponibilité de l\'équipe en temps réel (en croisant les RDV existants, les indisponibilités déclarées par chaque employé, et les services qu\'il pratique), propose les 3 meilleurs créneaux, gère les services complexes en plusieurs étapes (couleur + cut + brushing), confirme et crée le RDV dans l\'agenda. Pour modifier ou annuler, le client peut juste lui écrire — Zayna gère sans intervention de votre part.',
        ),
        _helpSection(
          Icons.psychology_rounded,
          (AppColors.plumBg, AppColors.plumFg),
          l?.tr('bot_settings.help_memory_title') ??
              'Mémoire client (3 niveaux)',
          l?.tr('bot_settings.help_memory_body') ??
              'Niveau 1 — Identité : nom, langue préférée, anniversaire (collectés au 1er contact). Niveau 2 — Sensibilité : type de cheveux/peau, allergies déclarées, préférences (sans coloration aux PPD, jamais d\'huile coco, etc.). Niveau 3 — Historique : 5 dernières visites avec dates, employés et services. À chaque message, Zayna recharge ces 3 couches pour personnaliser sa réponse — elle dit "Bonjour Sarah" et propose le mardi 14h si c\'est son créneau habituel.',
        ),
        _helpSection(
          Icons.warning_amber_rounded,
          (AppColors.redBg, AppColors.redFg),
          l?.tr('bot_settings.help_allergens_title') ??
              'Vigilance allergènes (2 niveaux)',
          l?.tr('bot_settings.help_allergens_body') ??
              'Niveau 1 — Allergies du client : Zayna les demande au 1er contact ("avez-vous des allergies connues ?") et les mémorise. À chaque résa suivante, elle croise et bloque si match avec un service à risque. Niveau 2 — Liste owner (vous) : la liste d\'allergènes à surveiller systématiquement (PPD, formaldéhyde, ammoniaque, thiomersal, résorcinol…). Zayna pose la question pré-résa quand ces ingrédients sont concernés, même si le client ne les a pas mentionnés. En cas de match : refus du booking + alternative proposée + escalade vers vous.',
        ),
        _helpSection(
          Icons.lightbulb_outline_rounded,
          (AppColors.amberBg, AppColors.amberFg),
          l?.tr('bot_settings.help_smart_title') ??
              'Suggestions intelligentes',
          l?.tr('bot_settings.help_smart_body') ??
              'Smart slots : Zayna détecte si un client a un créneau récurrent (3 visites le samedi 11h) et le propose en priorité aux prochaines réservations. Upsell : selon le service principal, elle suggère le complémentaire le plus rentable du salon (ex: cut → propose un brushing à -20%). Continuité : elle garde le même employé que les visites précédentes si possible, sinon explique pourquoi le change.',
        ),
        _helpSection(
          Icons.escalator_warning_rounded,
          (AppColors.orangeBg, AppColors.orangeFg),
          l?.tr('bot_settings.help_escalate_title') ?? 'Escalade intelligente',
          l?.tr('bot_settings.help_escalate_body') ??
              'Quand Zayna détecte un cas sensible (réclamation, demande hors-catalogue, allergie inconnue, sentiment client négatif détecté en analyse), elle vous envoie sur WhatsApp un résumé compact + 2 boutons "Répondre via Zayna" (vous dictez, Zayna formate et envoie au client) ou "Contacter directement" (Zayna donne le numéro client + s\'efface). La conversation reste en mode handover tant que vous ne la fermez pas.',
        ),
        _helpSection(
          Icons.school_outlined,
          (AppColors.blueBg, AppColors.blueFg),
          l?.tr('bot_settings.help_learn_title') ?? 'FAQ apprenante',
          l?.tr('bot_settings.help_learn_body') ??
              'Quand vous répondez à un client via Zayna en mode handover (avec le bouton "Répondre via Zayna"), elle mémorise la question + votre réponse + la langue + transforme la question en vecteur sémantique. À chaque future question similaire (même formulée autrement), Zayna cherche dans sa base par cosine similarity ≥ 0.85 et répond directement sans vous solliciter. Vous pouvez voir la liste, la nettoyer et supprimer ce qui ne s\'applique plus depuis cette page.',
        ),
        _helpSection(
          Icons.send_rounded,
          (AppColors.greenLight, AppColors.green),
          l?.tr('bot_settings.help_proactive_title') ??
              'Messages proactifs (4 types)',
          l?.tr('bot_settings.help_proactive_body') ??
              'Anniversaire (Marketing) : Zayna souhaite + offre cadeau aux clients qui ont opté-in pour le marketing, jour J. Réactivation 90j (Marketing) : relance 1× les clients silencieux depuis 3 mois. Avis Google (Utility) : J+1 après un RDV terminé, propose laisser un avis contre une remise sur la prochaine prestation. Place libérée (Utility) : quand un RDV est annulé et qu\'un client était sur liste d\'attente, alerte WhatsApp instantanée. Cap dur de 20 envois proactifs/jour pour éviter le spam.',
        ),
        _helpSection(
          Icons.bar_chart_rounded,
          (AppColors.goldBg, AppColors.goldFg),
          l?.tr('bot_settings.help_owner_title') ??
              'Zayna comme assistante owner',
          l?.tr('bot_settings.help_owner_body') ??
              'Depuis votre propre WhatsApp, vous pouvez interroger Zayna : "CA d\'avril ?", "RDV de demain ?", "qui est libre vendredi 15h ?", "combien j\'ai dépensé en charges ce mois ?", "top 5 clients VIP ?". Elle répond instantanément sans que vous ayez à ouvrir l\'app.',
        ),
        _helpSection(
          Icons.shield_outlined,
          (AppColors.beige, AppColors.greenDeep),
          l?.tr('bot_settings.help_safety_title') ?? 'Pause d\'urgence',
          l?.tr('bot_settings.help_safety_body') ??
              'Le toggle "Mettre Zayna en pause" stoppe immédiatement le traitement de TOUS les messages entrants : aucun nouveau message ne reçoit de réponse, aucun proactif n\'est envoyé. Les conversations en cours restent intactes mais figées. Réactivez en 1 clic quand vous êtes prêt. Utile en cas de bug détecté ou pour un événement exceptionnel (fermeture imprévue).',
        ),
        const SizedBox(height: 8),
        SoftButton(
          l?.tr('common_close') ?? 'Fermer',
          onTap: () => Navigator.pop(sheetCtx),
        ),
      ],
    ),
  );
}

Widget _helpSection(
    IconData icon, (Color, Color) tone, String title, String body) {
  return Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        IconTile(icon, bg: tone.$1, fg: tone.$2),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: AppText.body(14.5, w: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(body,
                  style: AppText.body(13,
                      c: AppColors.secondary600, h: 1.45)),
            ],
          ),
        ),
      ],
    ),
  );
}

class OwnerBotSettingsScreen extends ConsumerWidget {
  const OwnerBotSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final salonAsync = ref.watch(ownerSalonProvider);
    final isBiz = salonAsync.valueOrNull?.isBusiness == true;

    final wide = isWideLayout(context);
    final helpAction = Tooltip(
      message: l?.tr('bot_settings.help_tooltip') ?? 'Comment ça marche ?',
      child: RoundIconButton(
        icon: Icons.help_outline_rounded,
        onTap: () => showZaynaCapabilitiesSheet(context),
      ),
    );
    // Web dashboard (≥ 1100 px): dashboard header (back + help); the
    // Business pill lives in the Zayna status card there.
    final Widget title = wide
        ? DeskHeader(
            l?.tr('zayna_screen_title') ?? 'Assistante Zayna',
            onBack: () => Navigator.pop(context),
            actions: [helpAction],
          )
        : ScreenTitle(
            l?.tr('zayna_screen_title') ?? 'Assistante Zayna',
            subtitle: isBiz ? (l?.tr('plan.business') ?? 'Business') : null,
            onBack: () => Navigator.pop(context),
            actions: [helpAction],
          );

    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        bottom: false,
        child: MaxWidth(
          // Wide: DeskPage handles the 1280 / 720 columns itself.
          width: wide ? double.infinity : (isTablet(context) ? 1100 : 720),
          child: salonAsync.when(
            data: (salon) {
              if (salon == null) return _TitledLoading(title: title);
              if (!salon.isBusiness) {
                return _BusinessGate(l: l, title: title);
              }
              return _Body(salonId: salon.id, title: title);
            },
            loading: () => _TitledLoading(title: title),
            error: (e, _) => Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: Column(
                children: [
                  title,
                  Expanded(
                    child: Center(
                      child: Text('$e', style: AppText.muted(13)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TitledLoading extends StatelessWidget {
  final Widget title;
  const _TitledLoading({required this.title});

  @override
  Widget build(BuildContext context) => Padding(
        padding: isWideLayout(context)
            ? const EdgeInsets.fromLTRB(28, 20, 28, 0)
            : const EdgeInsets.fromLTRB(20, 12, 20, 0),
        child: Column(
          children: [
            title,
            const Expanded(
              child: Center(
                  child: CircularProgressIndicator(color: AppColors.green)),
            ),
          ],
        ),
      );
}

class _Body extends StatefulWidget {
  final String salonId;
  final Widget title;
  const _Body({required this.salonId, required this.title});

  @override
  State<_Body> createState() => _BodyState();
}

/// Latest client conversation + its last 2 messages (oldest first).
class _LatestConv {
  final DocumentReference<Map<String, dynamic>> ref;
  final Map<String, dynamic> data;
  final List<Map<String, dynamic>> messages;
  const _LatestConv(this.ref, this.data, this.messages);
}

class _BodyState extends State<_Body> {
  late final Stream<DocumentSnapshot<Map<String, dynamic>>> _stream;
  late final CollectionReference<Map<String, dynamic>> _convCol;

  /// One-shot reads, created once per screen open (never inline in build).
  late final Future<int?> _convCount;
  late final Future<_LatestConv?> _latestConv;
  late final Future<int?> _botRdvCount;
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    final salonRef =
        FirebaseFirestore.instance.collection('salons').doc(widget.salonId);
    _stream = salonRef.snapshots();
    _convCol = salonRef.collection('botConversations');
    _convCount = _countConversations();
    _latestConv = _loadLatestConversation();
    _botRdvCount = _countBotAppointmentsThisMonth();
  }

  /// Client conversations only (owner/employee chats with Zayna live in the
  /// same collection with role 'owner' / 'employee').
  Query<Map<String, dynamic>> get _clientConvs =>
      _convCol.where('role', isEqualTo: 'client');

  Future<int?> _countConversations() async {
    try {
      final agg = await _clientConvs.count().get();
      return agg.count ?? 0;
    } catch (e) {
      debugPrint('[Zayna] conversation count failed: $e');
      return null;
    }
  }

  Future<_LatestConv?> _loadLatestConversation() async {
    final q = await _clientConvs
        .orderBy('lastMessageAt', descending: true)
        .limit(1)
        .get();
    if (q.docs.isEmpty) return null;
    final doc = q.docs.first;
    final msgs = await doc.reference
        .collection('messages')
        .orderBy('timestamp', descending: true)
        .limit(8)
        .get();
    // Last 2 real messages (internal "[...]" log lines are skipped).
    final visible = msgs.docs
        .map((d) => d.data())
        .where((m) => !_isInternalBotLine(m))
        .take(2)
        .toList();
    return _LatestConv(doc.reference, doc.data(), visible.reversed.toList());
  }

  /// Appointments booked through Zayna this month. botTools.ts stamps
  /// `createdViaBot: true` + server `createdAt` on every bot booking (the
  /// Stripe webhook keeps both when a paid hold is promoted). Month window
  /// is UTC, same as the monthly quota reset (resetMonthlyBotQuotas).
  Future<int?> _countBotAppointmentsThisMonth() async {
    try {
      final now = DateTime.now().toUtc();
      final start = DateTime.utc(now.year, now.month, 1);
      final agg = await FirebaseFirestore.instance
          .collection('appointments')
          .where('salonId', isEqualTo: widget.salonId)
          .where('createdViaBot', isEqualTo: true)
          .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(start))
          .count()
          .get();
      return agg.count ?? 0;
    } catch (e) {
      debugPrint('[Zayna] bot appointment count failed: $e');
      return null;
    }
  }

  void _openConversations(int total) {
    final l = AppLocalizations.of(context);
    showAdaptiveSheet<void>(
      context,
      title: l?.tr('zayna_conversations_title') ?? 'Conversations',
      builder: (_) => _ConversationsList(query: _clientConvs, total: total),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final salonId = widget.salonId;
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _stream,
      builder: (context, snap) {
        if (!snap.hasData) {
          return _TitledLoading(title: widget.title);
        }
        final data = snap.data?.data() ?? {};
        final botStatus = data['botStatus'] as String? ?? 'pending';
        final botWhatsapp = data['botWhatsapp'] as String?;
        final setupComplete = data['botSetupComplete'] == true;
        final aiPromosEnabled = data['aiPromosEnabled'] == true;
        final quotaRaw = data['botMessageQuota'];
        final quota = quotaRaw is Map
            ? Map<String, dynamic>.from(quotaRaw)
            : <String, dynamic>{};
        final cfgRaw = data['botConfig'];
        final cfg = cfgRaw is Map
            ? Map<String, dynamic>.from(cfgRaw)
            : <String, dynamic>{};
        final proRaw = cfg['proactiveOptIn'];
        final pro = proRaw is Map
            ? Map<String, dynamic>.from(proRaw)
            : <String, dynamic>{};

        final paused = cfg['paused'] == true;
        final escalRaw = cfg['escalationCases'];
        final escal = escalRaw is Map
            ? Map<String, dynamic>.from(escalRaw)
            : <String, dynamic>{};
        final allergensRaw = cfg['allergens'];
        final allergens = allergensRaw is List
            ? allergensRaw.map((e) => e.toString()).toList()
            : <String>[];
        final faqRaw = cfg['faqBase'];
        final faqBase = faqRaw is List
            ? faqRaw
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
            : <Map<String, dynamic>>[];

        final hasNumber = botWhatsapp != null && botWhatsapp.isNotEmpty;
        final active = hasNumber && botStatus == 'active' && setupComplete;
        final tablet = isTablet(context);
        final wide = isWideLayout(context);

        final List<Widget> sections = switch (_tab) {
          0 => [
              _BehaviourCard(salonId: salonId, cfg: cfg),
              _ClientCapCard(
                  key: const ValueKey('client_cap'),
                  salonId: salonId,
                  cfg: cfg),
              _SetupWizardCard(botWhatsapp: botWhatsapp),
            ],
          1 => [
              _ProactivesCard(
                salonId: salonId,
                pro: pro,
                aiPromosEnabled: aiPromosEnabled,
              ),
              _EscalationCard(salonId: salonId, escal: escal),
            ],
          _ => [
              _AllergensCard(
                  key: const ValueKey('allergens'),
                  salonId: salonId,
                  allergens: allergens),
              _FaqBaseCard(salonId: salonId, faqBase: faqBase),
              _LearnedFaqCard(
                  key: const ValueKey('learned_faq'), salonId: salonId),
            ],
        };

        final left = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (wide)
              // Web dashboard: back / help live in the DeskHeader, the
              // status block becomes a white card.
              AppCard(
                padding: const EdgeInsets.all(20),
                child: _ZaynaHeader(
                  botWhatsapp: botWhatsapp,
                  hasNumber: hasNumber,
                  active: active,
                  paused: paused,
                  inCard: true,
                ),
              )
            else
              _ZaynaHeader(
                botWhatsapp: botWhatsapp,
                hasNumber: hasNumber,
                active: active,
                paused: paused,
              ),
            const SizedBox(height: 16),
            _UsageCard(quota: quota, botRdvCount: _botRdvCount),
            const SizedBox(height: 16),
            _LastConversationSection(
              latest: _latestConv,
              count: _convCount,
              botWhatsapp: hasNumber ? botWhatsapp : null,
              onSeeAll: _openConversations,
            ),
          ],
        );

        final right = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Segmented(
              items: [
                l?.tr('bot_settings.behaviour_title') ?? 'Comportement',
                l?.tr('zayna_tab_automations') ?? 'Automatisations',
                l?.tr('zayna_tab_knowledge') ?? 'Connaissances',
              ],
              selected: _tab,
              onSelect: (i) => setState(() => _tab = i),
            ),
            const SizedBox(height: 14),
            for (final s in sections)
              Padding(padding: const EdgeInsets.only(bottom: 12), child: s),
            const SizedBox(height: 8),
            _EmergencyPauseCard(salonId: salonId, paused: paused),
          ],
        );

        // Web dashboard: header + 2 columns (1 : 1.3) in a 1280 frame.
        if (wide) {
          return DeskPage(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                widget.title,
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 10, child: left),
                    const SizedBox(width: 16),
                    Expanded(flex: 13, child: right),
                  ],
                ),
              ],
            ),
          );
        }

        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          child: tablet
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: left),
                    const SizedBox(width: 28),
                    Expanded(child: right),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [left, const SizedBox(height: 20), right],
                ),
        );
      },
    );
  }
}

// ── Helpers ──────────────────────────────────────────────────────

String _waDigits(String phone) => phone.replaceAll(RegExp(r'[^0-9]'), '');

/// Light display grouping of an E.164 number. Unknown country codes are
/// shown as stored.
String _formatPhone(String raw) {
  final d = _waDigits(raw);
  if (d.isEmpty) return raw;
  if (d.length == 11 && d.startsWith('1')) {
    return '+1 ${d.substring(1, 4)} ${d.substring(4, 7)} ${d.substring(7)}';
  }
  for (final cc in const ['212', '213', '216', '33']) {
    final rest = d.length - cc.length;
    if (d.startsWith(cc) && rest == 9) {
      final r = d.substring(cc.length);
      return '+$cc ${r[0]} ${r.substring(1, 3)} ${r.substring(3, 5)} '
          '${r.substring(5, 7)} ${r.substring(7)}';
    }
  }
  return '+$d';
}

/// "À l'instant / Il y a 5min / Il y a 2h / Hier / Il y a 3j".
String _ago(DateTime t, AppLocalizations? l) {
  final diff = DateTime.now().difference(t);
  if (diff.inMinutes < 1) {
    return l?.tr('notifications_just_now') ?? 'À l\'instant';
  }
  if (diff.inMinutes < 60) {
    return (l?.tr('notifications_minutes_ago') ?? 'Il y a {min}min')
        .replaceAll('{min}', '${diff.inMinutes}');
  }
  if (diff.inHours < 24) {
    return (l?.tr('notifications_hours_ago') ?? 'Il y a {hours}h')
        .replaceAll('{hours}', '${diff.inHours}');
  }
  if (diff.inDays < 2) return l?.tr('notifications_yesterday') ?? 'Hier';
  return (l?.tr('notifications_days_ago') ?? 'Il y a {days}j')
      .replaceAll('{days}', '${diff.inDays}');
}

/// Status pill of a bot conversation, derived from its real fields
/// (whatsappBot.ts): handover / awaitingOwnerRelay → transferred to the
/// salon; active with an open 24h window → ongoing; otherwise closed.
/// No booking link is stored on the conversation, so "RDV pris" can't be
/// derived reliably and is not shown.
(String, Color, Color) _convStatus(
    Map<String, dynamic> data, AppLocalizations? l) {
  final status = data['status'] as String? ?? 'active';
  if (status == 'handover' ||
      status == 'awaitingOwnerRelay' ||
      data['closeReason'] == 'owner_chose_direct_contact') {
    return (
      l?.tr('zayna_conv_status_transferred') ?? 'Transférée au salon',
      AppColors.amberBg,
      AppColors.amberFg,
    );
  }
  final exp = (data['windowExpiresAt'] as Timestamp?)?.toDate();
  if (status == 'active' && (exp == null || exp.isAfter(DateTime.now()))) {
    return (
      l?.tr('zayna_conv_status_ongoing') ?? 'En cours',
      const Color(0xFFEFE9DD),
      const Color(0xFF5E6B57),
    );
  }
  return (
    l?.tr('zayna_conv_status_closed') ?? 'Terminée',
    AppColors.beige,
    AppColors.textMuted,
  );
}

String _convDisplayName(Map<String, dynamic> data) {
  final name = (data['clientName'] as String?)?.trim() ?? '';
  if (name.isNotEmpty) return name;
  final phone = data['senderWhatsapp'] as String? ?? '';
  return phone.isEmpty ? '—' : _formatPhone(phone);
}

class _ConvAvatar extends StatelessWidget {
  final Map<String, dynamic> data;
  static const double size = 36;
  const _ConvAvatar({required this.data});

  @override
  Widget build(BuildContext context) {
    final name = (data['clientName'] as String?)?.trim() ?? '';
    if (name.isNotEmpty) return Avatar(name, size: size);
    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
          color: AppColors.blueBg, shape: BoxShape.circle),
      child: Icon(Icons.person_outline_rounded,
          size: size * .5, color: AppColors.blueFg),
    );
  }
}

// ── 1. Header : avatar, status, bot number + copy ────────────────

class _ZaynaHeader extends StatefulWidget {
  final String? botWhatsapp;
  final bool hasNumber;
  final bool active;
  final bool paused;

  /// Web dashboard: rendered inside a card under the DeskHeader → no back
  /// / help buttons here (they are in the DeskHeader).
  final bool inCard;
  const _ZaynaHeader({
    required this.botWhatsapp,
    required this.hasNumber,
    required this.active,
    required this.paused,
    this.inCard = false,
  });

  @override
  State<_ZaynaHeader> createState() => _ZaynaHeaderState();
}

class _ZaynaHeaderState extends State<_ZaynaHeader> {
  bool _copied = false;

  Future<void> _copy() async {
    final l = AppLocalizations.of(context);
    await Clipboard.setData(ClipboardData(
        text: 'https://wa.me/${_waDigits(widget.botWhatsapp!)}'));
    if (!mounted) return;
    setState(() => _copied = true);
    showToast(context, l?.tr('bot_settings.wame_copied') ?? 'Lien copié');
    Future.delayed(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tablet = isTablet(context);
    Color dot;
    Color statusColor;
    String status;
    String? sub;
    if (!widget.hasNumber) {
      dot = AppColors.textDisabled;
      statusColor = AppColors.textMuted;
      status = l?.tr('bot_settings.status_not_provisioned') ??
          'Sender WhatsApp non provisionné';
      sub = l?.tr('bot_settings.status_not_provisioned_sub') ??
          'Contactez le support pour activer un numéro WhatsApp dédié à votre salon.';
    } else if (!widget.active) {
      dot = AppColors.gold;
      statusColor = AppColors.amberFg;
      status =
          l?.tr('bot_settings.status_pending') ?? 'Configuration à finaliser';
      sub = l?.tr('bot_settings.status_pending_sub') ??
          'Ouvrez WhatsApp et écrivez à votre numéro Zayna pour terminer la configuration.';
    } else if (widget.paused) {
      dot = AppColors.redDot;
      statusColor = AppColors.redFg;
      status = l?.tr('bot_settings.paused_title') ?? 'Zayna est en pause';
    } else {
      dot = const Color(0xFF5BAA4A);
      statusColor = AppColors.greenOk;
      status = l?.tr('bot_settings.status_active') ?? 'Zayna est active';
    }
    final avatar = tablet ? 60.0 : 54.0;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Pushed as a full-screen route (phone AND tablet) → back kept on
        // both, otherwise tablet users would have no way out.
        if (!widget.inCard) ...[
          RoundIconButton(
            icon: Icons.chevron_left_rounded,
            onTap: () => Navigator.maybePop(context),
          ),
          const SizedBox(width: 14),
        ],
        Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              width: avatar,
              height: avatar,
              decoration: const BoxDecoration(
                  color: AppColors.greenDark, shape: BoxShape.circle),
              child: Icon(Icons.auto_awesome,
                  color: AppColors.greenMint, size: avatar * .44),
            ),
            Positioned(
              right: 1,
              bottom: 1,
              child: Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  color: dot,
                  shape: BoxShape.circle,
                  border: Border.all(
                      color: widget.inCard ? AppColors.white : AppColors.cream,
                      width: 3),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text('Zayna',
                        style: AppText.title(tablet ? 32 : 28),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                  ),
                  const SizedBox(width: 8),
                  Pill(l?.tr('plan.business') ?? 'Business',
                      bg: AppColors.greenLight,
                      fg: AppColors.greenOk,
                      height: 22),
                ],
              ),
              const SizedBox(height: 3),
              Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration:
                        BoxDecoration(color: dot, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(status,
                        style: AppText.body(13,
                            w: FontWeight.w700, c: statusColor)),
                  ),
                ],
              ),
              if (sub != null) ...[
                const SizedBox(height: 3),
                Text(sub, style: AppText.muted(12)),
              ],
              if (widget.hasNumber) ...[
                const SizedBox(height: 4),
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        _formatPhone(widget.botWhatsapp!),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.body(13,
                            w: FontWeight.w600, c: AppColors.textMuted),
                      ),
                    ),
                    if (widget.active) ...[
                      const SizedBox(width: 8),
                      Tooltip(
                        message: l?.tr('bot_settings.wame_title') ??
                            'Lien WhatsApp à partager',
                        child: RoundIconButton(
                          icon: _copied
                              ? Icons.check_rounded
                              : Icons.copy_rounded,
                          fg: AppColors.green,
                          size: 32,
                          onTap: _copy,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ],
          ),
        ),
        if (!widget.inCard) ...[
          const SizedBox(width: 8),
          Tooltip(
            message:
                l?.tr('bot_settings.help_tooltip') ?? 'Comment ça marche ?',
            child: RoundIconButton(
              icon: Icons.help_outline_rounded,
              onTap: () => showZaynaCapabilitiesSheet(context),
            ),
          ),
        ],
      ],
    );
  }
}

// ── 2. Messages this month ───────────────────────────────────────

class _UsageCard extends StatelessWidget {
  final Map<String, dynamic> quota;
  final Future<int?> botRdvCount;
  const _UsageCard({required this.quota, required this.botRdvCount});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toString();
    final nf = NumberFormat.decimalPattern(locale);
    final allocated = (quota['monthlyAllocated'] as num?)?.toInt() ?? 1000;
    final used = (quota['monthlyUsed'] as num?)?.toInt() ?? 0;
    final oneShot = (quota['oneShotRemaining'] as num?)?.toInt() ?? 0;
    final pct = allocated > 0 ? (used / allocated).clamp(0.0, 1.0) : 0.0;
    final rawSub = quota['bonusSubscription'];
    final Map<String, dynamic>? sub =
        rawSub is Map ? Map<String, dynamic>.from(rawSub) : null;
    final subTier = (sub?['tier'] as num?)?.toInt();
    final cancelAtEnd = sub?['cancelAtPeriodEnd'] == true;

    Color barColor = AppColors.green;
    if (pct >= 0.9) {
      barColor = AppColors.redFg;
    } else if (pct >= 0.7) {
      barColor = AppColors.orangeFg;
    }

    // Quota resets on the 1st of each month (UTC) — resetMonthlyBotQuotas.
    final nowUtc = DateTime.now().toUtc();
    final nextReset = DateTime.utc(nowUtc.year, nowUtc.month + 1, 1);
    final renewal = (l?.tr('zayna_renewal_on') ?? 'Renouvellement le {date}')
        .replaceAll('{date}',
            DateFormat('d MMM', Localizations.localeOf(context).languageCode)
                .format(nextReset));
    final desktop = kIsWeb || Platform.isWindows || Platform.isMacOS || Platform.isLinux;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Text(
                      l?.tr('zayna_messages_this_month') ?? 'Messages ce mois',
                      style: AppText.body(14, w: FontWeight.w700),
                    ),
                  ),
                  Text.rich(TextSpan(children: [
                    TextSpan(
                      text: nf.format(used),
                      style: AppText.display(28,
                          c: pct >= 0.7 ? barColor : AppColors.greenDeep),
                    ),
                    TextSpan(
                      text: ' / ${nf.format(allocated)}',
                      style: AppText.body(14,
                          w: FontWeight.w600, c: AppColors.textMuted),
                    ),
                  ])),
                ],
              ),
              const SizedBox(height: 12),
              ProgressBar(pct, color: barColor, height: 10),
              const SizedBox(height: 12),
              FutureBuilder<int?>(
                future: botRdvCount,
                builder: (context, snap) {
                  final n = snap.data;
                  return Row(
                    children: [
                      if (n != null) ...[
                        const Icon(Icons.calendar_today_outlined,
                            size: 14, color: AppColors.green),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            (n == 1
                                    ? (l?.tr('zayna_rdv_by_zayna_one') ??
                                        '1 RDV pris par Zayna')
                                    : (l?.tr('zayna_rdv_by_zayna_many') ??
                                        '{n} RDV pris par Zayna'))
                                .replaceAll('{n}', '$n'),
                            style: AppText.body(12.5, w: FontWeight.w600),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ] else
                        const Spacer(),
                      Text(
                        renewal,
                        style: AppText.body(12.5,
                            w: FontWeight.w600, c: AppColors.textMuted),
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              const Icon(Icons.inventory_2_outlined,
                  size: 14, color: AppColors.textMuted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  (l?.tr('bot_quota_oneshot_left') ??
                          'Envois ponctuels restants : {n}')
                      .replaceAll('{n}', '$oneShot'),
                  style: AppText.muted(12),
                ),
              ),
              // Desktop only: Apple AND Google Play forbid linking to an
              // external payment page for a digital service in the app.
              if (desktop)
                LinkText(
                  l?.tr('bot_quota_manage') ?? 'Gérer mon abonnement bot',
                  onTap: () => openBotBillingPage(context),
                ),
            ],
          ),
        ),
        if (subTier != null) ...[
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: cancelAtEnd ? AppColors.amberBg : AppColors.greenSoft,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(Icons.subscriptions_rounded,
                    size: 16,
                    color: cancelAtEnd ? AppColors.amberFg : AppColors.greenOk),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    cancelAtEnd
                        ? (l?.tr('bot_quota_bonus_ending') ??
                                'Bonus +{n} msg/mois — annulation programmée')
                            .replaceAll('{n}', '$subTier')
                        : (l?.tr('bot_quota_bonus_active') ??
                                'Abonnement bonus actif : +{n} msg/mois')
                            .replaceAll('{n}', '$subTier'),
                    style: AppText.body(12.5,
                        w: FontWeight.w700,
                        c: cancelAtEnd ? AppColors.amberFg : AppColors.greenOk),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

// ── 3. Last conversation ─────────────────────────────────────────

class _LastConversationSection extends StatelessWidget {
  final Future<_LatestConv?> latest;
  final Future<int?> count;
  final String? botWhatsapp;
  final ValueChanged<int> onSeeAll;
  const _LastConversationSection({
    required this.latest,
    required this.count,
    required this.botWhatsapp,
    required this.onSeeAll,
  });

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FutureBuilder<int?>(
          future: count,
          builder: (context, snap) {
            final n = snap.data ?? 0;
            return SectionLabel(
              l?.tr('zayna_last_conversation') ?? 'Dernière conversation',
              trailing: n > 0
                  ? LinkText(
                      (l?.tr('zayna_see_all_n') ?? 'Voir les {n}')
                          .replaceAll('{n}', '$n'),
                      onTap: () => onSeeAll(n),
                    )
                  : null,
            );
          },
        ),
        const SizedBox(height: 6),
        FutureBuilder<_LatestConv?>(
          future: latest,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const AppCard(
                child: SizedBox(
                  height: 80,
                  child: Center(
                      child: CircularProgressIndicator(color: AppColors.green)),
                ),
              );
            }
            if (snap.hasError) {
              return AppCard(
                child: Text(
                  l?.tr('common_load_error') ??
                      'Impossible de charger les données. Vérifiez votre connexion.',
                  style: AppText.muted(13),
                ),
              );
            }
            final conv = snap.data;
            if (conv == null) return _EmptyConversations(botWhatsapp: botWhatsapp);
            return _ConversationCard(conv: conv);
          },
        ),
      ],
    );
  }
}

class _EmptyConversations extends StatelessWidget {
  final String? botWhatsapp;
  const _EmptyConversations({required this.botWhatsapp});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final digits = botWhatsapp == null ? '' : _waDigits(botWhatsapp!);
    final link = 'https://wa.me/$digits';
    return AppCard(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
      child: Column(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: const BoxDecoration(
                color: AppColors.greenLight, shape: BoxShape.circle),
            child: const Icon(Icons.chat_bubble_outline,
                color: AppColors.green, size: 22),
          ),
          const SizedBox(height: 10),
          Text(
            l?.tr('zayna_conv_empty_title') ??
                'Aucune conversation pour l\'instant',
            textAlign: TextAlign.center,
            style: AppText.body(15, w: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            l?.tr('zayna_conv_empty_body') ??
                'Partagez le lien de Zayna à vos clientes pour qu\'elles lui écrivent sur WhatsApp.',
            textAlign: TextAlign.center,
            style: AppText.muted(13),
          ),
          if (digits.isNotEmpty) ...[
            const SizedBox(height: 14),
            Container(
              height: 44,
              padding: const EdgeInsets.only(left: 14, right: 5),
              decoration: BoxDecoration(
                color: AppColors.cream,
                borderRadius: BorderRadius.circular(22),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'wa.me/$digits',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.body(13,
                          w: FontWeight.w700, c: AppColors.greenOk),
                    ),
                  ),
                  Tooltip(
                    message: l?.tr('bot_settings.wame_copy') ?? 'Copier',
                    child: RoundIconButton(
                      icon: Icons.copy_rounded,
                      fg: AppColors.green,
                      size: 34,
                      onTap: () async {
                        await Clipboard.setData(ClipboardData(text: link));
                        if (!context.mounted) return;
                        showToast(context,
                            l?.tr('bot_settings.wame_copied') ?? 'Lien copié');
                      },
                    ),
                  ),
                  const SizedBox(width: 6),
                  PrimaryButton(
                    l?.tr('zayna_share') ?? 'Partager',
                    icon: Icons.ios_share,
                    height: 34,
                    expand: false,
                    onTap: () => Share.share(link),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              l?.tr('bot_settings.wame_hint') ??
                  'À coller sur la bio Instagram, profil Google, etc.',
              textAlign: TextAlign.center,
              style: AppText.muted(11.5),
            ),
          ],
        ],
      ),
    );
  }
}

class _ConversationCard extends StatelessWidget {
  final _LatestConv conv;
  const _ConversationCard({required this.conv});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final data = conv.data;
    final (label, bg, fg) = _convStatus(data, l);
    final lastAt = (data['lastMessageAt'] as Timestamp?)?.toDate();
    final hm = DateFormat.Hm(Localizations.localeOf(context).languageCode);
    return AppCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: Row(
              children: [
                _ConvAvatar(data: data),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_convDisplayName(data),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.body(14, w: FontWeight.w700)),
                      if (lastAt != null)
                        Text(_ago(lastAt, l), style: AppText.muted(12)),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Pill(label, bg: bg, fg: fg),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFEFE9DD),
              borderRadius: BorderRadius.circular(16),
            ),
            child: conv.messages.isEmpty
                ? Text(l?.tr('zayna_conv_no_messages') ?? 'Aucun message',
                    style: AppText.muted(12.5))
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < conv.messages.length; i++) ...[
                        if (i > 0) const SizedBox(height: 8),
                        _MessageBubble(msg: conv.messages[i], hm: hm),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  final Map<String, dynamic> msg;
  final DateFormat hm;
  const _MessageBubble({required this.msg, required this.hm});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final out = msg['direction'] == 'out';
    var text = (msg['text'] as String?)?.trim() ?? '';
    // Owner replies relayed through Zayna are logged as "[relay] …".
    final relay = out && text.startsWith('[relay]');
    if (relay) text = text.substring('[relay]'.length).trim();
    if (text.isEmpty && msg['mediaUrl'] != null) {
      text = l?.tr('zayna_conv_media') ?? 'Pièce jointe';
    }
    final ts = (msg['timestamp'] as Timestamp?)?.toDate();
    final author = relay
        ? (l?.tr('zayna_conv_salon') ?? 'Salon')
        : 'Zayna';
    return Align(
      alignment: out ? Alignment.centerRight : Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: out ? .82 : .8,
        alignment: out ? Alignment.centerRight : Alignment.centerLeft,
        child: Align(
          alignment: out ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: out ? const Color(0xFFDCEBD3) : Colors.white,
              borderRadius: out
                  ? const BorderRadius.only(
                      topLeft: Radius.circular(16),
                      topRight: Radius.circular(16),
                      bottomLeft: Radius.circular(16),
                      bottomRight: Radius.circular(4))
                  : const BorderRadius.only(
                      topLeft: Radius.circular(16),
                      topRight: Radius.circular(16),
                      bottomRight: Radius.circular(16),
                      bottomLeft: Radius.circular(4)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (out)
                  Text(author,
                      style: AppText.body(10.5,
                          w: FontWeight.w700, c: AppColors.greenOk)),
                Text(text,
                    maxLines: 6,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.body(13.5, h: 1.4)),
                if (ts != null)
                  Align(
                    alignment: Alignment.centerRight,
                    widthFactor: 1,
                    child: Text(
                      hm.format(ts),
                      style: AppText.body(10,
                          c: out
                              ? const Color(0xFF5E6B57)
                              : AppColors.textMuted),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ── "Voir les N" : read-only list of client conversations ────────

class _ConversationsList extends StatefulWidget {
  final Query<Map<String, dynamic>> query;
  final int total;
  const _ConversationsList({required this.query, required this.total});

  static const int kLimit = 30;

  @override
  State<_ConversationsList> createState() => _ConversationsListState();
}

class _ConversationsListState extends State<_ConversationsList> {
  late final Future<QuerySnapshot<Map<String, dynamic>>> _future;

  @override
  void initState() {
    super.initState();
    _future = widget.query
        .orderBy('lastMessageAt', descending: true)
        .limit(_ConversationsList.kLimit)
        .get();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return FutureBuilder<QuerySnapshot<Map<String, dynamic>>>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Center(
                child: CircularProgressIndicator(color: AppColors.green)),
          );
        }
        if (snap.hasError) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              l?.tr('common_load_error') ??
                  'Impossible de charger les données. Vérifiez votre connexion.',
              style: AppText.muted(13),
            ),
          );
        }
        final docs = snap.data?.docs ?? const [];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.total > docs.length)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  (l?.tr('zayna_conv_latest_n') ??
                          'Les {n} plus récentes sur {total}')
                      .replaceAll('{n}', '${docs.length}')
                      .replaceAll('{total}', '${widget.total}'),
                  style: AppText.muted(12.5),
                ),
              ),
            AppCard(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              child: Column(
                children: [
                  for (var i = 0; i < docs.length; i++) ...[
                    if (i > 0)
                      const Divider(height: 1, color: AppColors.divider),
                    _ConvRow(doc: docs[i]),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ConvRow extends StatefulWidget {
  final QueryDocumentSnapshot<Map<String, dynamic>> doc;
  const _ConvRow({required this.doc});

  @override
  State<_ConvRow> createState() => _ConvRowState();
}

/// Bot log entries such as "[handover template sent to owner X]" are
/// stored as messages for the audit trail but are not conversation text.
bool _isInternalBotLine(Map<String, dynamic> m) {
  final t = (m['text'] as String? ?? '').trim();
  return t.startsWith('[') && t.endsWith(']');
}

class _ConvRowState extends State<_ConvRow> {
  late final Future<Map<String, dynamic>?> _lastMsg;

  @override
  void initState() {
    super.initState();
    _lastMsg = widget.doc.reference
        .collection('messages')
        .orderBy('timestamp', descending: true)
        .limit(5)
        .get()
        .then((q) => q.docs
            .map((d) => d.data())
            .where((m) => !_isInternalBotLine(m))
            .firstOrNull);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final data = widget.doc.data();
    final (label, bg, fg) = _convStatus(data, l);
    final lastAt = (data['lastMessageAt'] as Timestamp?)?.toDate();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ConvAvatar(data: data),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(_convDisplayName(data),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.body(14, w: FontWeight.w700)),
                    ),
                    if (lastAt != null)
                      Text(_ago(lastAt, l), style: AppText.muted(11.5)),
                  ],
                ),
                const SizedBox(height: 2),
                FutureBuilder<Map<String, dynamic>?>(
                  future: _lastMsg,
                  builder: (context, snap) {
                    final m = snap.data;
                    var text = (m?['text'] as String?)?.trim() ?? '';
                    if (text.startsWith('[relay]')) {
                      text = text.substring('[relay]'.length).trim();
                    }
                    if (m != null && text.isEmpty && m['mediaUrl'] != null) {
                      text = l?.tr('zayna_conv_media') ?? 'Pièce jointe';
                    }
                    return Text(
                      text.isEmpty ? ' ' : text,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.muted(12.5),
                    );
                  },
                ),
                const SizedBox(height: 6),
                Pill(label, bg: bg, fg: fg, height: 22),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Shared section card ───────────────────────────────────────────

class _SectionCard extends StatelessWidget {
  final String title;
  final String? desc;
  final Widget? trailing;
  final List<Widget> children;
  const _SectionCard({
    required this.title,
    this.desc,
    this.trailing,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(title,
                    style: AppText.body(15, w: FontWeight.w800)),
              ),
              ?trailing,
            ],
          ),
          if (desc != null) ...[
            const SizedBox(height: 4),
            Text(desc!,
                style: AppText.body(12.5, c: AppColors.textMuted, h: 1.4)),
          ],
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    );
  }
}

// ── 5. Emergency pause (bottom of the page) ──────────────────────

class _EmergencyPauseCard extends StatelessWidget {
  final String salonId;
  final bool paused;
  const _EmergencyPauseCard({required this.salonId, required this.paused});

  Future<void> _toggle(BuildContext context, bool v) async {
    if (v) {
      // Confirm before pausing
      final l = AppLocalizations.of(context);
      final ok = await showConfirm(
        context,
        icon: Icons.pause_circle_outline,
        title: l?.tr('bot_settings.pause_confirm_title') ??
            'Mettre Zayna en pause ?',
        text: l?.tr('bot_settings.pause_confirm_body') ??
            'Aucun message ne sera traité jusqu\'à réactivation. Les conversations en cours sont gelées.',
        confirm: l?.tr('bot_settings.pause_confirm_ok') ?? 'Mettre en pause',
        cancel: l?.tr('common_cancel') ?? 'Annuler',
      );
      if (!ok) return;
    }
    await _botUpdate(salonId, {'botConfig.paused': v});
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Container(
      constraints: const BoxConstraints(minHeight: 68),
      padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: const Color(0xFFF0CFC7)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  paused
                      ? (l?.tr('bot_settings.paused_title') ??
                          'Zayna est en pause')
                      : (l?.tr('bot_settings.help_safety_title') ??
                          'Pause d\'urgence'),
                  style: AppText.body(14.5,
                      w: FontWeight.w700, c: AppColors.redFg),
                ),
                const SizedBox(height: 2),
                Text(
                  paused
                      ? (l?.tr('bot_settings.paused_desc') ??
                          'Aucun message entrant n\'est traité.')
                      : (l?.tr('bot_settings.active_desc') ??
                          'Coupez l\'assistante en 1 clic en cas d\'urgence.'),
                  style: AppText.muted(12),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          AppToggle(
            value: paused,
            activeColor: AppColors.redDot,
            onChanged: (v) => _toggle(context, v),
          ),
        ],
      ),
    );
  }
}

// ── Proactive opt-ins ─────────────────────────────────────────────

class _ProactivesCard extends StatelessWidget {
  final String salonId;
  final Map<String, dynamic> pro;
  final bool aiPromosEnabled;
  const _ProactivesCard({
    required this.salonId,
    required this.pro,
    required this.aiPromosEnabled,
  });

  Future<void> _toggle(String key, bool value) async {
    await _botUpdate(salonId, {'botConfig.proactiveOptIn.$key': value});
  }

  /// Show the same in-app explanation Zayna would give when she returns
  /// `needs_ai_promo_config`: the proactive flow depends on AI promos
  /// being enabled with the discount/threshold config set. CTA jumps to
  /// the Promotions screen where "Réductions intelligentes" lives.
  Future<void> _showAiPromoGate(BuildContext context) async {
    final l = AppLocalizations.of(context);
    final ok = await showConfirm(
      context,
      icon: Icons.auto_awesome_rounded,
      tone: AppColors.green,
      toneBg: AppColors.greenSoft,
      title: l?.tr('bot_settings.ai_gate_title') ??
          'Réductions intelligentes requises',
      text: l?.tr('bot_settings.ai_gate_body') ??
          'Ces messages envoient une réduction au client. Activez d\'abord les Réductions intelligentes (avec les % à appliquer) dans la page Promotions.',
      confirm: l?.tr('bot_settings.ai_gate_configure') ?? 'Configurer',
      cancel: l?.tr('common_cancel') ?? 'Annuler',
    );
    if (!ok || !context.mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const OwnerPromotionsScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final gatedNote = aiPromosEnabled
        ? null
        : (l?.tr('bot_settings.needs_ai_promos') ??
            'Nécessite Réductions intelligentes');
    return _SectionCard(
      title: l?.tr('bot_settings.proactives_title') ?? 'Messages proactifs',
      desc: l?.tr('bot_settings.proactives_desc') ??
          'Zayna envoie ces messages automatiquement aux clients concernés. Cap de 20 envois par jour.',
      children: [
        // G3 + G2 depend on aiPromosEnabled (the discount %s come from
        // aiPromoConfig). When AI promos is off, the proactive CF
        // silently skips the salon — gate the toggle here so the
        // misconfig can't happen. Pour le owner : un tap sur le toggle
        // ouvre un dialog qui le redirige vers la page Promotions.
        _toggleRow(
          label: l?.tr('bot_settings.g3_label') ?? 'Anniversaire',
          desc: l?.tr('bot_settings.g3_desc') ??
              'Souhait + offre (Marketing — opt-in client requis)',
          value: pro['g3'] != false,
          onChanged: aiPromosEnabled ? (v) => _toggle('g3', v) : null,
          gatedNote: gatedNote,
          onGatedTap: () => _showAiPromoGate(context),
        ),
        _toggleRow(
          label: l?.tr('bot_settings.g2_label') ?? 'Réactivation absence',
          desc: l?.tr('bot_settings.g2_desc') ??
              'Relance les clients silencieux (Marketing — opt-in client requis)',
          value: pro['g2'] != false,
          onChanged: aiPromosEnabled ? (v) => _toggle('g2', v) : null,
          gatedNote: gatedNote,
          onGatedTap: () => _showAiPromoGate(context),
        ),
        _toggleRow(
          label: l?.tr('bot_settings.j2_label') ?? 'Demande d\'avis Google',
          desc: l?.tr('bot_settings.j2_desc') ??
              'Envoyé J+1 après un RDV terminé (Utility, sans opt-in)',
          value: pro['j2'] != false,
          onChanged: (v) => _toggle('j2', v),
        ),
        _toggleRow(
          label: l?.tr('bot_settings.k3_label') ?? 'Place libérée (waitlist)',
          desc: l?.tr('bot_settings.k3_desc') ??
              'Notifie les clients en liste d\'attente (Utility)',
          value: pro['k3'] != false,
          onChanged: (v) => _toggle('k3', v),
        ),
      ],
    );
  }

  Widget _toggleRow({
    required String label,
    required String desc,
    required bool value,
    required ValueChanged<bool>? onChanged,
    String? gatedNote,
    VoidCallback? onGatedTap,
  }) {
    final isGated = onChanged == null;
    return InkWell(
      onTap: isGated ? onGatedTap : null,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: AppText.body(14.5,
                        w: FontWeight.w700,
                        c: isGated
                            ? AppColors.textDisabled
                            : AppColors.greenDeep),
                  ),
                  const SizedBox(height: 2),
                  Text(desc, style: AppText.muted(12.5)),
                  if (isGated && gatedNote != null) ...[
                    const SizedBox(height: 6),
                    Pill(gatedNote,
                        icon: Icons.lock_outline_rounded,
                        bg: AppColors.amberBg,
                        fg: AppColors.amberFg,
                        height: 22),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            Opacity(
              opacity: isGated ? 0.45 : 1,
              child: AppToggle(
                value: isGated ? false : value,
                onChanged: isGated ? (_) => onGatedTap?.call() : onChanged,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Behaviour (tone, upsell) ──────────────────────────────────────

class _BehaviourCard extends StatelessWidget {
  final String salonId;
  final Map<String, dynamic> cfg;
  const _BehaviourCard({required this.salonId, required this.cfg});

  Future<void> _set(String field, dynamic value) async {
    await _botUpdate(salonId, {'botConfig.$field': value});
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tone = cfg['tone'] as String? ?? 'friendly';
    final upsell = cfg['upsellEnabled'] != false; // default true
    final tones = <(String, String)>[
      ('friendly', l?.tr('bot_settings.tone_friendly') ?? 'Amical'),
      (
        'professional',
        l?.tr('bot_settings.tone_professional') ?? 'Professionnel'
      ),
      ('casual', l?.tr('bot_settings.tone_casual') ?? 'Décontracté'),
      ('formal', l?.tr('bot_settings.tone_formal') ?? 'Formel'),
    ];
    return _SectionCard(
      title: l?.tr('bot_settings.tone_label') ?? 'Ton de la conversation',
      children: [
        // All tones on one line, equal widths.
        Row(
          children: [
            for (final (i, t) in tones.indexed) ...[
              if (i > 0) const SizedBox(width: 6),
              Expanded(
                child: _ToneChip(
                  t.$2,
                  active: tone == t.$1,
                  onTap: () => _set('tone', t.$1),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        const Divider(height: 1, color: AppColors.divider),
        ListRow(
          padding: const EdgeInsets.symmetric(vertical: 8),
          title: l?.tr('bot_settings.upsell_label') ??
              'Suggestions d\'add-ons',
          subtitle: l?.tr('bot_settings.upsell_desc') ??
              'Zayna propose des prestations complémentaires lors d\'une réservation',
          trailing: AppToggle(
            value: upsell,
            onChanged: (v) => _set('upsellEnabled', v),
          ),
        ),
      ],
    );
  }
}

// ── Learned FAQ ───────────────────────────────────────────────────

class _LearnedFaqCard extends StatefulWidget {
  final String salonId;
  const _LearnedFaqCard({super.key, required this.salonId});

  @override
  State<_LearnedFaqCard> createState() => _LearnedFaqCardState();
}

class _LearnedFaqCardState extends State<_LearnedFaqCard> {
  static const int _kInitialCount = 5;
  bool _expanded = false;
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _stream =
      FirebaseFirestore.instance
          .collection('salons')
          .doc(widget.salonId)
          .collection('botKnowledge')
          .orderBy('lastUsedAt', descending: true)
          .limit(50)
          .snapshots();

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return _SectionCard(
      title: l?.tr('bot_settings.faq_title') ?? 'FAQ apprenante',
      desc: l?.tr('bot_settings.faq_desc') ??
          'Zayna mémorise vos réponses pour répondre directement aux prochaines questions similaires.',
      children: [
        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: _stream,
          builder: (context, snap) {
            if (!snap.hasData) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(
                    child: CircularProgressIndicator(color: AppColors.green)),
              );
            }
            final docs = snap.data?.docs ?? [];
            if (docs.isEmpty) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  l?.tr('bot_settings.faq_empty') ??
                      'Aucune réponse mémorisée pour l\'instant. Zayna apprend dès que vous répondez à un client via elle.',
                  style: AppText.muted(12.5)
                      .copyWith(fontStyle: FontStyle.italic),
                ),
              );
            }
            final visible =
                _expanded ? docs : docs.take(_kInitialCount).toList();
            final hidden = docs.length - visible.length;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < visible.length; i++) ...[
                  if (i > 0)
                    const Divider(height: 1, color: AppColors.divider),
                  _FaqRow(
                    docRef: visible[i].reference,
                    data: visible[i].data(),
                  ),
                ],
                if (docs.length > _kInitialCount)
                  Center(
                    child: LinkText(
                      _expanded
                          ? (l?.tr('bot_settings.faq_show_less') ??
                              'Voir moins')
                          : (l?.tr('bot_settings.faq_show_more') ??
                                  'Voir les {count} autres')
                              .replaceAll('{count}', hidden.toString()),
                      onTap: () => setState(() => _expanded = !_expanded),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

/// Q/A tile shared by the pre-filled and learned FAQ lists.
class _FaqTile extends StatelessWidget {
  final String question;
  final String answer;
  final Widget? badge;
  final List<Widget> actions;
  const _FaqTile({
    required this.question,
    required this.answer,
    this.badge,
    this.actions = const [],
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(question, style: AppText.body(14, w: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(answer,
                    style: AppText.body(13,
                        c: const Color(0xFF5E6B57), h: 1.45)),
                if (badge != null) ...[const SizedBox(height: 8), badge!],
              ],
            ),
          ),
          ...actions,
        ],
      ),
    );
  }
}

Widget _tileAction(IconData icon, VoidCallback onTap, {String? tooltip}) =>
    IconButton(
      onPressed: onTap,
      tooltip: tooltip,
      icon: Icon(icon, size: 18, color: AppColors.textMuted),
      visualDensity: VisualDensity.compact,
    );

class _FaqRow extends StatelessWidget {
  final DocumentReference<Map<String, dynamic>> docRef;
  final Map<String, dynamic> data;
  const _FaqRow({required this.docRef, required this.data});

  Future<void> _delete(BuildContext context) async {
    final l = AppLocalizations.of(context);
    final ok = await showConfirm(
      context,
      icon: Icons.delete_outline_rounded,
      title: l?.tr('bot_settings.faq_delete_title') ??
          'Supprimer cette réponse ?',
      text: l?.tr('bot_settings.faq_delete_body') ??
          'Zayna ne pourra plus utiliser cette réponse pour les questions similaires.',
      confirm: l?.tr('common_delete') ?? 'Supprimer',
      cancel: l?.tr('common_cancel') ?? 'Annuler',
    );
    if (ok) {
      await docRef.delete();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final question = data['question'] as String? ?? '';
    final answer = data['answer'] as String? ?? '';
    final used = (data['askedCount'] as num?)?.toInt() ?? 0;
    final usedLabel = used == 1
        ? (l?.tr('bot_settings.faq_reuse_one') ?? '1 réutilisation')
        : (l?.tr('bot_settings.faq_reuse_many') ?? '{n} réutilisations')
            .replaceAll('{n}', '$used');
    return _FaqTile(
      question: question,
      answer: answer,
      badge: Pill(usedLabel,
          bg: AppColors.blueBg, fg: AppColors.blueFg, height: 22),
      actions: [
        _tileAction(Icons.delete_outline_rounded, () => _delete(context),
            tooltip: l?.tr('common_delete') ?? 'Supprimer'),
      ],
    );
  }
}

// ── Setup wizard relaunch ─────────────────────────────────────────

class _SetupWizardCard extends StatelessWidget {
  final String? botWhatsapp;
  const _SetupWizardCard({required this.botWhatsapp});

  Future<void> _open(BuildContext context) async {
    final wa = (botWhatsapp ?? '').replaceAll(RegExp(r'[^0-9]'), '');
    if (wa.isEmpty) return;
    final url = Uri.parse('https://wa.me/$wa?text=${Uri.encodeComponent("aide")}');
    final ok = await launchUrl(url, mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              AppLocalizations.of(context)?.tr('common_whatsapp_open_error') ??
                  'Impossible d\'ouvrir WhatsApp.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final disabled = botWhatsapp == null || botWhatsapp!.isEmpty;
    return AppCard(
      color: AppColors.greenSoft,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const IconTile(Icons.chat_bubble_outline,
                  bg: AppColors.white, fg: AppColors.greenOk),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  l?.tr('bot_settings.wizard_title') ?? 'Discuter avec Zayna',
                  style: AppText.body(15, w: FontWeight.w800),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            l?.tr('bot_settings.wizard_desc') ??
                'Ouvre WhatsApp avec votre numéro Zayna pour relancer la configuration ou modifier des règles métier en discutant.',
            style: AppText.body(13, c: AppColors.secondary600, h: 1.45),
          ),
          const SizedBox(height: 14),
          Opacity(
            opacity: disabled ? 0.5 : 1,
            child: PrimaryButton(
              l?.tr('bot_settings.wizard_cta') ?? 'Ouvrir WhatsApp avec Zayna',
              icon: Icons.open_in_new_rounded,
              color: AppColors.whatsapp,
              height: 48,
              onTap: disabled ? null : () => _open(context),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Per-client daily message cap ──────────────────────────────────
//
// Owner-tunable rate-limit applied by `_checkClientDailyCap` in
// whatsappBot.ts. When `enabled == false`, the CF skips the cap check
// entirely (a client can send unlimited messages in 24h). When enabled,
// the slider value (clamped 30..100 in UI; CF clamps 1..500 defensively)
// becomes the per-client per-day ceiling. Hitting the ceiling routes to
// the existing handover-to-owner flow.
//
// Defaults preserve legacy behavior: `enabled=true, messagesPerDay=30`
// when the field is missing on a salon doc.

class _ClientCapCard extends StatefulWidget {
  final String salonId;
  final Map<String, dynamic> cfg;
  const _ClientCapCard({super.key, required this.salonId, required this.cfg});

  @override
  State<_ClientCapCard> createState() => _ClientCapCardState();
}

class _ClientCapCardState extends State<_ClientCapCard> {
  // Local mirror so the slider stays responsive while the write
  // round-trips Firestore. Debounced commit on slider end.
  late bool _enabled;
  late double _value;

  @override
  void initState() {
    super.initState();
    final raw = widget.cfg['clientDailyCap'];
    final map = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    _enabled = map['enabled'] == true; // default OFF (opt-in)
    final v = (map['messagesPerDay'] as num?)?.toInt() ?? 30;
    _value = v.clamp(30, 100).toDouble();
  }

  @override
  void didUpdateWidget(covariant _ClientCapCard old) {
    super.didUpdateWidget(old);
    // Reflect external changes (e.g. another device, or after a
    // Firestore round-trip) without clobbering an in-flight slide.
    final raw = widget.cfg['clientDailyCap'];
    final map = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    final remoteEnabled = map['enabled'] == true;
    final remoteValue =
        ((map['messagesPerDay'] as num?)?.toInt() ?? 30).clamp(30, 100).toDouble();
    if (remoteEnabled != _enabled || (remoteValue - _value).abs() > 0.01) {
      setState(() {
        _enabled = remoteEnabled;
        _value = remoteValue;
      });
    }
  }

  Future<void> _writeEnabled(bool v) async {
    // When activating, show an info dialog so the owner understands
    // what the cap protects against (quota abuse from a single client
    // burning their monthly Zayna message budget). On cancel, the
    // toggle stays off — no Firestore write.
    if (v) {
      final l = AppLocalizations.of(context);
      final ok = await showConfirm(
        context,
        icon: Icons.speed_rounded,
        tone: AppColors.green,
        toneBg: AppColors.greenSoft,
        title: l?.tr('bot_settings.client_cap_enable_title') ??
            'Activer la limite par client ?',
        text: l?.tr('bot_settings.client_cap_enable_body') ??
            'Cette option plafonne le nombre de messages que Zayna traite par client et par 24h. Elle évite qu\'un seul utilisateur (curieux ou spammeur) ne consomme votre quota mensuel à lui seul. Au-delà du plafond, Zayna transfère la conversation à votre WhatsApp.',
        confirm: l?.tr('bot_settings.client_cap_enable_ok') ?? 'Activer',
        cancel: l?.tr('common_cancel') ?? 'Annuler',
      );
      if (!ok) return;
    }
    if (!mounted) return;
    setState(() => _enabled = v);
    await _botUpdate(widget.salonId, {
      'botConfig.clientDailyCap.enabled': v,
      'botConfig.clientDailyCap.messagesPerDay': _value.toInt(),
    });
  }

  Future<void> _writeValue(int v) async {
    await _botUpdate(widget.salonId, {'botConfig.clientDailyCap.messagesPerDay': v});
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const IconTile(Icons.speed_rounded,
                  bg: AppColors.greenSoft, fg: AppColors.greenOk),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l?.tr('bot_settings.client_cap_title') ??
                          'Limite par client (24h)',
                      style: AppText.body(15, w: FontWeight.w800),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _enabled
                          ? (l?.tr('bot_settings.client_cap_desc_on') ??
                              'Plafond le nombre de messages que Zayna traite par client et par jour.')
                          : (l?.tr('bot_settings.client_cap_desc_off') ??
                              'Aucune limite — Zayna répond sans plafond par client.'),
                      style: AppText.muted(12.5),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              AppToggle(value: _enabled, onChanged: _writeEnabled),
            ],
          ),
          if (_enabled) ...[
            const SizedBox(height: 14),
            const Divider(height: 1, color: AppColors.divider),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    (l?.tr('bot_settings.client_cap_slider_label') ??
                            '{n} messages / client / jour')
                        .replaceAll('{n}', '${_value.toInt()}'),
                    style: AppText.body(13, w: FontWeight.w700),
                  ),
                ),
                Text(
                  '${_value.toInt()}',
                  style: AppText.display(20, c: AppColors.green),
                ),
              ],
            ),
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 4,
                activeTrackColor: AppColors.green,
                inactiveTrackColor: AppColors.greenLight,
                thumbColor: AppColors.greenOk,
                overlayShape:
                    const RoundSliderOverlayShape(overlayRadius: 16),
                thumbShape:
                    const RoundSliderThumbShape(enabledThumbRadius: 8),
              ),
              child: Slider(
                value: _value,
                min: 30,
                max: 100,
                divisions: 7, // 30, 40, 50, 60, 70, 80, 90, 100
                onChanged: (v) => setState(() => _value = v),
                onChangeEnd: (v) => _writeValue(v.toInt()),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('30', style: AppText.body(10.5, c: AppColors.textDisabled)),
                Text('100', style: AppText.body(10.5, c: AppColors.textDisabled)),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              l?.tr('bot_settings.client_cap_hint') ??
                  'Au-delà, Zayna transfère la conversation à votre WhatsApp pour que vous repreniez la main.',
              style: AppText.body(12, c: AppColors.textMuted, h: 1.45),
            ),
          ],
        ],
      ),
    );
  }
}

// ── Escalation cases ──────────────────────────────────────────────

class _EscalationCard extends StatelessWidget {
  final String salonId;
  final Map<String, dynamic> escal;
  const _EscalationCard({required this.salonId, required this.escal});

  static const _kCases = [
    'complaint',
    'price_dispute',
    'unknown_allergy',
    'service_unavailable',
    'refund_request',
    'sensitive_topic',
  ];

  Future<void> _toggle(String key, bool v) async {
    await _botUpdate(salonId, {'botConfig.escalationCases.$key': v});
  }

  String _label(AppLocalizations? l, String key) {
    final fallback = {
      'complaint': 'Réclamation client',
      'price_dispute': 'Désaccord sur un prix',
      'unknown_allergy': 'Allergie non répertoriée',
      'service_unavailable': 'Service hors catalogue',
      'refund_request': 'Demande de remboursement',
      'sensitive_topic': 'Sujet sensible (santé, etc.)',
    }[key]!;
    return l?.tr('bot_settings.escal_$key') ?? fallback;
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return _SectionCard(
      title: l?.tr('bot_settings.escal_title') ?? 'Cas d\'escalade',
      desc: l?.tr('bot_settings.escal_desc') ??
          'Quand l\'un de ces cas est détecté, Zayna vous transfère la conversation par WhatsApp.',
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final key in _kCases)
              Builder(builder: (_) {
                // Default ON: missing key OR explicit true → active.
                final value = escal[key] != false;
                return AppChip(
                  _label(l, key),
                  active: value,
                  leading: Icon(
                    value ? Icons.check_rounded : Icons.add_rounded,
                    size: 16,
                    color: value ? AppColors.greenMint : AppColors.textMuted,
                  ),
                  onTap: () => _toggle(key, !value),
                );
              }),
          ],
        ),
      ],
    );
  }
}

// ── Allergens to monitor ──────────────────────────────────────────

class _AllergensCard extends StatefulWidget {
  final String salonId;
  final List<String> allergens;
  const _AllergensCard({super.key, required this.salonId, required this.allergens});

  @override
  State<_AllergensCard> createState() => _AllergensCardState();
}

class _AllergensCardState extends State<_AllergensCard> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _add(String value) async {
    final v = value.trim();
    if (v.isEmpty) return;
    if (widget.allergens.contains(v)) return;
    await _botUpdate(widget.salonId, {
      'botConfig.allergens': FieldValue.arrayUnion([v])
    });
    _ctrl.clear();
  }

  Future<void> _remove(String v) async {
    await _botUpdate(widget.salonId, {
      'botConfig.allergens': FieldValue.arrayRemove([v])
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return _SectionCard(
      title: l?.tr('bot_settings.allergens_title') ?? 'Allergènes à surveiller',
      desc: l?.tr('bot_settings.allergens_desc') ??
          'Liste des ingrédients à risque (PPD, formaldéhyde, ammoniaque…). Zayna alerte le client si un service en contient et bloque la résa en cas de match avec ses allergies déclarées.',
      children: [
        if (widget.allergens.isNotEmpty) ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final a in widget.allergens) _AllergenChip(label: a, onRemove: () => _remove(a)),
            ],
          ),
          const SizedBox(height: 12),
        ],
        Row(
          children: [
            Expanded(
              child: TextField(
 inputFormatters: [LengthLimitingTextInputFormatter(2000)],
                controller: _ctrl,
                onSubmitted: _add,
                style: AppText.body(14.5, w: FontWeight.w600),
                decoration: InputDecoration(
                  hintText: l?.tr('bot_settings.allergens_hint') ??
                      'Ex: PPD, formaldéhyde, résorcinol…',
                  fillColor: AppColors.cream,
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Tooltip(
              message: l?.tr('common_add') ?? 'Ajouter',
              child: RoundIconButton(
                icon: Icons.add_rounded,
                bg: AppColors.green,
                fg: Colors.white,
                onTap: () => _add(_ctrl.text),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _AllergenChip extends StatelessWidget {
  final String label;
  final VoidCallback onRemove;
  const _AllergenChip({required this.label, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 34,
      padding: const EdgeInsets.only(left: 12, right: 4),
      decoration: BoxDecoration(
        color: AppColors.redBg,
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label,
              style: AppText.body(13, w: FontWeight.w700, c: AppColors.redFg)),
          const SizedBox(width: 2),
          InkWell(
            onTap: onRemove,
            customBorder: const CircleBorder(),
            child: const Padding(
              padding: EdgeInsets.all(5),
              child: Icon(Icons.close_rounded, size: 16, color: AppColors.redFg),
            ),
          ),
        ],
      ),
    );
  }
}

// ── FAQ pré-remplie (faqBase) ─────────────────────────────────────

class _FaqBaseCard extends StatelessWidget {
  final String salonId;
  final List<Map<String, dynamic>> faqBase;
  const _FaqBaseCard({required this.salonId, required this.faqBase});

  Future<void> _delete(String id) async {
    final updated = faqBase.where((q) => q['id'] != id).toList();
    await _botUpdate(salonId, {'botConfig.faqBase': updated});
  }

  Future<void> _editOrAdd(BuildContext context, [Map<String, dynamic>? existing]) async {
    final l = AppLocalizations.of(context);
    final qCtrl = TextEditingController(text: existing?['question'] as String? ?? '');
    final aCtrl = TextEditingController(text: existing?['answer'] as String? ?? '');
    final ok = await showAdaptiveSheet<bool>(
      context,
      title: existing == null
          ? (l?.tr('bot_settings.faqbase_add') ?? 'Ajouter une réponse')
          : (l?.tr('bot_settings.faqbase_edit') ?? 'Modifier la réponse'),
      heightFactor: 0.75,
      builder: (dCtx) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppField(
            controller: qCtrl,
            maxLines: 2,
            label: l?.tr('bot_settings.faqbase_q_label') ?? 'Question',
            hint: l?.tr('bot_settings.faqbase_q_hint') ??
                'Ex: Faites-vous des balayages sur cheveux noirs ?',
          ),
          const SizedBox(height: 14),
          AppField(
            controller: aCtrl,
            maxLines: 4,
            label: l?.tr('bot_settings.faqbase_a_label') ?? 'Réponse de Zayna',
            hint: l?.tr('bot_settings.faqbase_a_hint') ??
                'Ex: Oui, sur cheveux noirs nous proposons un balayage progressif…',
          ),
          const SizedBox(height: 20),
          PrimaryButton(
            l?.tr('common_save') ?? 'Enregistrer',
            height: 50,
            onTap: () => Navigator.pop(dCtx, true),
          ),
          const SizedBox(height: 8),
          SoftButton(
            l?.tr('common_cancel') ?? 'Annuler',
            onTap: () => Navigator.pop(dCtx, false),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final question = qCtrl.text.trim();
    final answer = aCtrl.text.trim();
    if (question.isEmpty || answer.isEmpty) return;

    final id = existing?['id'] as String? ??
        DateTime.now().millisecondsSinceEpoch.toString();
    final updated = [...faqBase];
    final idx = updated.indexWhere((q) => q['id'] == id);
    final entry = {
      'id': id,
      'question': question,
      'answer': answer,
      'updatedAt': DateTime.now().toIso8601String(),
    };
    if (idx >= 0) {
      updated[idx] = entry;
    } else {
      updated.add(entry);
    }
    await _botUpdate(salonId, {'botConfig.faqBase': updated});
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return _SectionCard(
      title: l?.tr('bot_settings.faqbase_title') ?? 'FAQ pré-remplie',
      desc: l?.tr('bot_settings.faqbase_desc') ??
          'Pré-rédigez les réponses aux questions courantes. Zayna les utilise en priorité (avant la FAQ apprenante et avant le LLM).',
      trailing: LinkText(
        '+ ${l?.tr('common_add') ?? 'Ajouter'}',
        onTap: () => _editOrAdd(context),
      ),
      children: [
        if (faqBase.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              l?.tr('bot_settings.faqbase_empty') ??
                  'Aucune FAQ pré-remplie. Cliquez sur + pour en ajouter.',
              style: AppText.muted(12.5).copyWith(fontStyle: FontStyle.italic),
            ),
          )
        else
          for (var i = 0; i < faqBase.length; i++) ...[
            if (i > 0) const Divider(height: 1, color: AppColors.divider),
            _FaqTile(
              question: faqBase[i]['question']?.toString() ?? '',
              answer: faqBase[i]['answer']?.toString() ?? '',
              actions: [
                _tileAction(Icons.edit_outlined,
                    () => _editOrAdd(context, faqBase[i]),
                    tooltip: l?.tr('bot_settings.faqbase_edit') ??
                        'Modifier la réponse'),
                _tileAction(Icons.delete_outline_rounded,
                    () => _delete(faqBase[i]['id']?.toString() ?? ''),
                    tooltip: l?.tr('common_delete') ?? 'Supprimer'),
              ],
            ),
          ],
      ],
    );
  }
}

// ── Business plan gate ────────────────────────────────────────────

/// Upsell screen shown to Free + Essential plan owners when they tap the
/// "Assistant BOT" entry. Replaces the previous flat "Business only"
/// gate. Three sections:
///   1. Hero header with a looping WhatsApp-style chat preview cycling
///      through Zayna's capabilities (4 scenarios × 3s = 12s loop).
///   2. Feature bullets that describe what Zayna does, in the owner's
///      terms (not technical).
///   3. CTA pushing to OwnerSubscriptionScreen for the upgrade.
///
/// Keeps the source order text-first for screen-readers; visual ordering
/// is preserved via Column for native a11y tree.
class _BusinessGate extends StatefulWidget {
  final AppLocalizations? l;
  final Widget title;
  const _BusinessGate({required this.l, required this.title});

  @override
  State<_BusinessGate> createState() => _BusinessGateState();
}

class _BusinessGateState extends State<_BusinessGate>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  int _scene = 0;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          if (!mounted) return;
          setState(() => _scene = (_scene + 1) % 4);
          _ctrl.forward(from: 0);
        }
      });
    _ctrl.forward();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  // 4 scenarios, each a pair (client → Zayna). Stay short so they read
  // at-a-glance during the 3s window. Texts are i18n-keyed.
  List<({String tr, String fallback, bool fromZayna})> _scenes(int i) {
    switch (i) {
      case 0:
        return [
          (
            tr: 'bot_upsell.scene1_client',
            fallback: 'Salam, RDV mardi 18h pour une coupe ?',
            fromZayna: false
          ),
          (
            tr: 'bot_upsell.scene1_zayna',
            fallback: "Bonjour ! Mardi 18h c'est libre avec Sarah. Je confirme ?",
            fromZayna: true
          ),
        ];
      case 1:
        return [
          (
            tr: 'bot_upsell.scene2_client',
            fallback: 'Tu te souviens de mes allergies ?',
            fromZayna: false
          ),
          (
            tr: 'bot_upsell.scene2_zayna',
            fallback: 'Oui Yasmin, ammoniaque et sulfates. On reste sur Olaplex.',
            fromZayna: true
          ),
        ];
      case 2:
        return [
          (
            tr: 'bot_upsell.scene3_client',
            fallback: 'Vous ouvrez à quelle heure dimanche ?',
            fromZayna: false
          ),
          (
            tr: 'bot_upsell.scene3_zayna',
            fallback: '10h - 19h en continu. À dimanche !',
            fromZayna: true
          ),
        ];
      default:
        return [
          (
            tr: 'bot_upsell.scene4_zayna',
            fallback: "Salut Marie 👋 RDV demain 14h avec Sophie. À demain !",
            fromZayna: true
          ),
          (
            tr: 'bot_upsell.scene4_client',
            fallback: 'Merci, confirmé !',
            fromZayna: false
          ),
        ];
    }
    // Unreachable — default returns above.
  }

  @override
  Widget build(BuildContext context) {
    final l = widget.l;
    final scenes = _scenes(_scene);

    final features = <Widget>[
      _Feature(
        icon: Icons.chat_bubble_rounded,
        iconBg: AppColors.greenSoft,
        iconColor: AppColors.greenOk,
        title: l?.tr('bot_upsell.feat1_title') ??
            'Réservations 24/7 sur WhatsApp',
        body: l?.tr('bot_upsell.feat1_body') ??
            'Plus aucun appel manqué la nuit ou le dimanche. Vos clients réservent directement par WhatsApp et Zayna prend le RDV à votre place.',
      ),
      _Feature(
        icon: Icons.favorite_rounded,
        iconBg: AppColors.plumBg,
        iconColor: AppColors.plumFg,
        title: l?.tr('bot_upsell.feat2_title') ??
            'Mémoire client personnalisée',
        body: l?.tr('bot_upsell.feat2_body') ??
            'Préférences, allergies, dernière prestation : Zayna se souvient de chaque cliente et adapte ses réponses sans que vous ayez à le lui dire.',
      ),
      _Feature(
        icon: Icons.flash_on_rounded,
        iconBg: AppColors.amberBg,
        iconColor: AppColors.amberFg,
        title: l?.tr('bot_upsell.feat3_title') ??
            'Rappels et promos automatiques',
        body: l?.tr('bot_upsell.feat3_body') ??
            'Rappels J-1 et H-1 envoyés tout seuls, win-back des clientes inactives, promo anniversaire — sans rien faire de votre côté.',
      ),
      _Feature(
        icon: Icons.insights_rounded,
        iconBg: AppColors.blueBg,
        iconColor: AppColors.blueFg,
        title: l?.tr('bot_upsell.feat4_title') ??
            'Votre tableau de bord WhatsApp',
        body: l?.tr('bot_upsell.feat4_body') ??
            'Demandez à Zayna depuis votre propre WhatsApp : « CA d\'avril ? », « Qui est libre vendredi 15h ? », « Mes top clientes VIP ? ». Elle répond directement.',
      ),
    ];

    final wide = isWideLayout(context);
    final content = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!wide) ...[
              widget.title,
              const SizedBox(height: 16),
            ],
            // ── Hero header + animated chat preview ────────────────
            HeroCard(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: AppColors.cream.withValues(alpha: 0.1),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(Icons.auto_awesome,
                            size: 18, color: AppColors.greenMint),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              l?.tr('bot_upsell.title') ??
                                  'Zayna, votre assistante WhatsApp',
                              style: AppText.display(18, c: AppColors.cream),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              l?.tr('bot_upsell.subtitle') ??
                                  'Elle répond, réserve et fidélise vos clients sur WhatsApp, 24h/24, dans leur langue.',
                              style: AppText.body(12.5,
                                  c: AppColors.greenBar, h: 1.4),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  Divider(
                      height: 26,
                      color: AppColors.cream.withValues(alpha: 0.12)),
                  _ChatPreview(
                    key: ValueKey('scene_$_scene'),
                    bubbles: scenes,
                    l: l,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // ── Feature bullets ─────────────────────────────────────
            AppCard(
              child: Column(
                children: [
                  for (final f in features)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      child: f,
                    ),
                ],
              ),
            ),
            const SizedBox(height: 18),

            // ── CTA ─────────────────────────────────────────────────
            PrimaryButton(
              l?.tr('bot_upsell.cta') ?? 'Passer à Business pour activer Zayna',
              icon: Icons.workspace_premium_rounded,
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const OwnerSubscriptionScreen(),
                  ),
                );
              },
            ),
            const SizedBox(height: 10),
            // Same sheet the header help-icon opens on the Business
            // version of this screen — reusing it keeps a single source
            // of truth for "what Zayna can do".
            OutlineButton(
              l?.tr('bot_upsell.see_capabilities') ??
                  'Voir toutes les capacités',
              icon: Icons.menu_book_rounded,
              onTap: () => showZaynaCapabilitiesSheet(context),
            ),
            const SizedBox(height: 12),
            Text(
              l?.tr('bot_upsell.cta_hint') ??
                  '1000 messages WhatsApp inclus par mois',
              textAlign: TextAlign.center,
              style: AppText.muted(12),
            ),
          ],
        );

    // Web dashboard: header across the page, upsell in a centered 720
    // column.
    if (wide) {
      return DeskPage(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            widget.title,
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: content,
              ),
            ),
          ],
        ),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
      child: MaxWidth(child: content),
    );
  }
}

/// Two chat bubbles that fade in sequentially. Keyed on the scene index
/// by the parent so swapping scenes rebuilds the widget and re-plays the
/// entry animation.
class _ChatPreview extends StatefulWidget {
  const _ChatPreview({
    super.key,
    required this.bubbles,
    required this.l,
  });
  final List<({String tr, String fallback, bool fromZayna})> bubbles;
  final AppLocalizations? l;

  @override
  State<_ChatPreview> createState() => _ChatPreviewState();
}

class _ChatPreviewState extends State<_ChatPreview>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..forward();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 140,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = 0; i < widget.bubbles.length; i++) ...[
            _AnimatedBubble(
              controller: _ctrl,
              delay: i == 0 ? 0.0 : 0.45,
              text: widget.l?.tr(widget.bubbles[i].tr) ??
                  widget.bubbles[i].fallback,
              fromZayna: widget.bubbles[i].fromZayna,
            ),
            if (i < widget.bubbles.length - 1) const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }
}

class _AnimatedBubble extends StatelessWidget {
  const _AnimatedBubble({
    required this.controller,
    required this.delay,
    required this.text,
    required this.fromZayna,
  });

  final AnimationController controller;
  final double delay;
  final String text;
  final bool fromZayna;

  @override
  Widget build(BuildContext context) {
    final anim = CurvedAnimation(
      parent: controller,
      curve: Interval(delay, (delay + 0.5).clamp(0, 1),
          curve: Curves.easeOutCubic),
    );
    return AnimatedBuilder(
      animation: anim,
      builder: (context, child) {
        return Opacity(
          opacity: anim.value,
          child: Transform.translate(
            offset: Offset(0, (1 - anim.value) * 8),
            child: child,
          ),
        );
      },
      // Mockup convention: client bubbles on the right (cream), Zayna on
      // the left (translucent green) — read from the client's thread.
      child: Align(
        alignment:
            fromZayna ? Alignment.centerLeft : Alignment.centerRight,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 270),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: fromZayna ? const Color(0x389CC98A) : AppColors.cream,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Text(
              text,
              style: AppText.body(13,
                  c: fromZayna ? AppColors.cream : AppColors.greenDark,
                  h: 1.45),
            ),
          ),
        ),
      ),
    );
  }
}

class _Feature extends StatelessWidget {
  const _Feature({
    required this.icon,
    required this.iconBg,
    required this.iconColor,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final Color iconBg;
  final Color iconColor;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        IconTile(icon, bg: iconBg, fg: iconColor),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: AppText.body(14.5, w: FontWeight.w700)),
              const SizedBox(height: 3),
              Text(body, style: AppText.body(12.5, c: AppColors.textMuted, h: 1.45)),
            ],
          ),
        ),
      ],
    );
  }
}

/// Every Zayna setting write goes through here: a refused / offline write
/// used to fail silently (the switch just snapped back) — now the owner
/// gets told.
Future<void> _botUpdate(String salonId, Map<String, Object?> data) async {
  try {
    await FirebaseFirestore.instance
        .collection('salons')
        .doc(salonId)
        .update(data);
  } catch (e) {
    final ctx = NotificationService.navigatorKey.currentContext;
    if (ctx != null && ctx.mounted) {
      ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(SnackBar(
        content: Text(AppLocalizations.of(ctx)?.tr('common_save_error') ??
            'Enregistrement impossible. Réessayez.'),
        backgroundColor: Colors.red,
      ));
    }
  }
}

/// Tone selector chip — equal-width segment on a single line.
class _ToneChip extends StatelessWidget {
  const _ToneChip(this.label, {required this.active, required this.onTap});
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: active ? AppColors.greenDark : Colors.white,
        shape: StadiumBorder(
            side: active
                ? BorderSide.none
                : const BorderSide(color: AppColors.border)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: SizedBox(
            height: 36,
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text(
                    label,
                    maxLines: 1,
                    style: AppText.body(12.5,
                        w: FontWeight.w700,
                        c: active ? AppColors.cream : AppColors.greenDeep),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}
