// Nouveau Zayna (Meta Cloud API) — branchement de ZaynaView (maquette
// option A) sur les vraies données :
//   salons/{id}            → wa.*, botConfig.*, botMessageQuota, plan
//   salons/{id}/botConversations (role client, 3 dernières)
//   salons/{id}/botKnowledge     (FAQ apprise)
//   appointments createdViaBot   (RDV pris par Zayna ce mois)
// Actions : Cloud Functions createWaConnectSession / disconnectWa
// (functions/src/waConnect.ts), écritures directes de botConfig.* (comme
// l'ancien écran), liens externes (WhatsApp, WhatsApp Manager, facturation).
import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/app_localizations.dart';
import '../../theme/app_colors.dart';
import '../../widgets/ds/ui.dart';
import '../owner_subscription_screen.dart';
import 'zayna_view.dart';

/// Cas de transfert gérés par le serveur (`botConfig.escalationCases.<clé>`).
const _kEscalationKeys = [
  'complaint',
  'price_dispute',
  'unknown_allergy',
  'service_unavailable',
  'refund_request',
  'sensitive_topic',
];
const _kEscalationFallback = {
  'complaint': 'Réclamation client',
  'price_dispute': 'Désaccord sur un prix',
  'unknown_allergy': 'Allergie non répertoriée',
  'service_unavailable': 'Service hors catalogue',
  'refund_request': 'Demande de remboursement',
  'sensitive_topic': 'Sujet sensible (santé, etc.)',
};

/// Ton : 3 choix de la maquette → valeurs serveur.
const _kTones = ['friendly', 'professional', 'casual'];

/// Automatisations : interrupteur → `botConfig.proactiveOptIn.<clé>`.
const _kAutoKeys = {
  ZaynaToggle.birthday: 'g3',
  ZaynaToggle.reactivation: 'g2',
  ZaynaToggle.googleReview: 'j2',
  ZaynaToggle.freedSlot: 'k3',
};

class ZaynaPage extends StatefulWidget {
  final String salonId;
  const ZaynaPage({super.key, required this.salonId});

  @override
  State<ZaynaPage> createState() => _ZaynaPageState();
}

class _ZaynaPageState extends State<ZaynaPage> {
  late final DocumentReference<Map<String, dynamic>> _salonRef =
      FirebaseFirestore.instance.collection('salons').doc(widget.salonId);
  late final Stream<DocumentSnapshot<Map<String, dynamic>>> _salon = _salonRef.snapshots();
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _convs = _salonRef
      .collection('botConversations')
      .where('role', isEqualTo: 'client')
      .orderBy('lastMessageAt', descending: true)
      .limit(3)
      .snapshots();
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _learned = _salonRef
      .collection('botKnowledge')
      .orderBy('lastUsedAt', descending: true)
      .limit(50)
      .snapshots();
  late final Future<int> _botRdv = _countBotAppointmentsThisMonth();

  Timer? _allergensDebounce;
  bool _connecting = false; // local « connexion en cours » until wa.status moves

  @override
  void dispose() {
    _allergensDebounce?.cancel();
    super.dispose();
  }

  String _tr(String k, String fb) {
    final v = AppLocalizations.of(context)?.tr(k);
    return (v == null || v == k) ? fb : v;
  }

  // ── Data ───────────────────────────────────────────────────

  Future<int> _countBotAppointmentsThisMonth() async {
    try {
      final now = DateTime.now().toUtc();
      final agg = await FirebaseFirestore.instance
          .collection('appointments')
          .where('salonId', isEqualTo: widget.salonId)
          .where('createdViaBot', isEqualTo: true)
          .where('createdAt', isGreaterThanOrEqualTo: Timestamp.fromDate(DateTime.utc(now.year, now.month, 1)))
          .count()
          .get();
      return agg.count ?? 0;
    } catch (_) {
      return 0;
    }
  }

  static String _digits(String s) => s.replaceAll(RegExp(r'[^0-9]'), '');

  static String _prettyPhone(String e164) {
    final d = _digits(e164);
    if (d.startsWith('212') && d.length == 12) {
      return '+212 ${d[3]} ${d.substring(4, 6)} ${d.substring(6, 8)} ${d.substring(8, 10)} ${d.substring(10)}';
    }
    if (d.startsWith('33') && d.length == 11) {
      return '+33 ${d[2]} ${d.substring(3, 5)} ${d.substring(5, 7)} ${d.substring(7, 9)} ${d.substring(9)}';
    }
    if (d.startsWith('1') && d.length == 11) {
      return '+1 ${d.substring(1, 4)} ${d.substring(4, 7)} ${d.substring(7)}';
    }
    return d.isEmpty ? '' : '+$d';
  }

  ZaynaState _state(
    Map<String, dynamic> salon,
    List<QueryDocumentSnapshot<Map<String, dynamic>>> convs,
    List<QueryDocumentSnapshot<Map<String, dynamic>>> learned,
    int botRdv,
  ) {
    final wa = (salon['wa'] as Map?)?.cast<String, dynamic>() ?? const {};
    final cfg = (salon['botConfig'] as Map?)?.cast<String, dynamic>() ?? const {};
    final quota = (salon['botMessageQuota'] as Map?)?.cast<String, dynamic>() ?? const {};
    final tpl = (wa['templates'] as Map?)?.cast<String, dynamic>() ?? const {};
    final business = salon['plan'] == 'business';

    final waStatus = wa['status'] as String? ?? 'not_connected';
    final ready = (tpl['ready'] as num?)?.toInt() ?? 0;
    final total = (tpl['total'] as num?)?.toInt() ?? 16;
    ZaynaStatus status;
    if (!business) {
      status = ZaynaStatus.notBusiness;
    } else if (waStatus == 'connected') {
      status = ready < total ? ZaynaStatus.preparing : ZaynaStatus.active;
    } else if (waStatus == 'disconnected' || waStatus == 'offboarded') {
      status = _connecting ? ZaynaStatus.connecting : ZaynaStatus.disconnected;
    } else if (waStatus == 'connecting' || _connecting) {
      status = ZaynaStatus.connecting;
    } else {
      status = ZaynaStatus.notConnected;
    }

    final reason = switch (wa['disconnectReason']) {
      'number_changed' => ZaynaDisconnectReason.numberChanged,
      'inactive_14d' => ZaynaDisconnectReason.inactive14Days,
      _ => ZaynaDisconnectReason.removedFromApp,
    };

    final phone = wa['displayPhone'] as String? ?? salon['botWhatsapp'] as String? ?? '';
    final connectedAt = (wa['connectedAt'] as Timestamp?)?.toDate();
    final locale = Localizations.localeOf(context).toLanguageTag();

    final toneIdx = _kTones.indexOf(cfg['tone'] as String? ?? 'friendly');
    final cap = (cfg['clientDailyCap'] as Map?)?.cast<String, dynamic>() ?? const {};
    final escal = (cfg['escalationCases'] as Map?)?.cast<String, dynamic>() ?? const {};
    final pro = (cfg['proactiveOptIn'] as Map?)?.cast<String, dynamic>() ?? const {};
    final allergens = (cfg['allergens'] is List)
        ? (cfg['allergens'] as List).map((e) => e.toString()).join('\n')
        : (cfg['allergens']?.toString() ?? '');
    final faqBase = (cfg['faqBase'] is List)
        ? (cfg['faqBase'] as List).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList()
        : const <Map<String, dynamic>>[];

    return ZaynaState(
      status: status,
      salonName: salon['name'] as String? ?? '',
      displayPhone: _prettyPhone(phone),
      waLink: 'wa.me/${_digits(phone)}',
      zaynaPhone: _prettyPhone(wa['platformPhone'] as String? ?? ''),
      templatesReady: ready,
      templatesTotal: total,
      paymentIssue: wa['paymentIssue'] == true,
      disconnectReason: reason,
      retreatHours: (cfg['humanTakeoverHours'] as num?)?.toInt() ?? 12,
      paused: cfg['paused'] == true,
      messagesThisMonth: (quota['monthlyUsed'] as num?)?.toInt() ?? 0,
      appointmentsByZayna: botRdv,
      metaAccountName: wa['verifiedName'] as String? ?? '',
      connectedOn: connectedAt == null ? '' : DateFormat.yMMMd(locale).format(connectedAt),
      tone: toneIdx < 0 ? 0 : toneIdx,
      messageLimitPerDay: (cap['messagesPerDay'] as num?)?.toInt() ?? 20,
      transferCases: {
        for (var i = 0; i < _kEscalationKeys.length; i++)
          if (escal[_kEscalationKeys[i]] != false) i,
      },
      transferLabels: [
        for (final k in _kEscalationKeys) _tr('bot_settings.escal_$k', _kEscalationFallback[k]!),
      ],
      enabled: {
        for (final e in _kAutoKeys.entries)
          if (pro[e.value] != false) e.key,
      },
      allergens: allergens,
      faq: [
        for (final f in faqBase)
          ZaynaFaq(f['question'] as String? ?? '', f['answer'] as String? ?? ''),
        for (final d in learned)
          ZaynaFaq(d.data()['question'] as String? ?? '', d.data()['answer'] as String? ?? '', learned: true),
      ],
      conversations: [
        for (final c in convs) _conv(c.data()),
      ],
    );
  }

  ZaynaConversation _conv(Map<String, dynamic> c) {
    final at = (c['lastMessageAt'] as Timestamp?)?.toDate();
    String when = '';
    if (at != null) {
      final diff = DateTime.now().difference(at);
      when = diff.inMinutes < 60
          ? '${diff.inMinutes} min'
          : diff.inHours < 24
              ? '${diff.inHours} h'
              : DateFormat.MMMd(Localizations.localeOf(context).toLanguageTag()).format(at);
    }
    final status = switch (c['status']) {
      'handover' || 'awaitingOwnerRelay' => ZaynaConvStatus.transferred,
      'closed' => ZaynaConvStatus.done,
      _ => ZaynaConvStatus.inProgress,
    };
    return ZaynaConversation(
      name: (c['clientName'] as String?)?.trim().isNotEmpty == true
          ? c['clientName'] as String
          : _prettyPhone(c['senderWhatsapp'] as String? ?? ''),
      lastMessage: c['lastMessageText'] as String? ?? c['escalationSummary'] as String? ?? '',
      timeLabel: when,
      status: status,
    );
  }

  // ── Actions ────────────────────────────────────────────────

  Future<void> _update(Map<String, Object?> data) async {
    try {
      await _salonRef.update(data);
    } catch (_) {
      if (mounted) showToast(context, _tr('common_save_error', "Impossible d'enregistrer. Réessayez."));
    }
  }

  Future<void> _open(String url) async {
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }

  Future<void> _connect() async {
    setState(() => _connecting = true);
    try {
      final lang = Localizations.localeOf(context).languageCode;
      final res = await FirebaseFunctions.instance
          .httpsCallable('createWaConnectSession')
          .call({'lang': lang});
      final url = (res.data as Map?)?['url'] as String?;
      if (url == null) throw Exception('no url');
      await _open(url);
    } catch (e) {
      if (!mounted) return;
      setState(() => _connecting = false);
      showToast(context, _tr('zw.connectError', 'La connexion n\'a pas pu démarrer. Réessayez.'));
    }
  }

  Future<void> _disconnect() async {
    try {
      await FirebaseFunctions.instance.httpsCallable('disconnectWa').call();
    } catch (_) {
      if (mounted) showToast(context, _tr('common_save_error', "Impossible d'enregistrer. Réessayez."));
    }
  }

  void _openFaqEditor({ZaynaFaq? existing, required List<Map<String, dynamic>> faqBase}) {
    final q = TextEditingController(text: existing?.question ?? '');
    final a = TextEditingController(text: existing?.answer ?? '');
    showContentSheet<void>(
      context,
      title: _tr('zw.faq', 'FAQ'),
      child: Builder(
        builder: (ctx) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppField(controller: q, hint: _tr('zw.faqQuestion', 'Question')),
            const SizedBox(height: 10),
            AppField(controller: a, hint: _tr('zw.faqAnswer', 'Réponse'), maxLines: 3),
            const SizedBox(height: 16),
            PrimaryButton(_tr('common_save', 'Enregistrer'), height: 50, onTap: () async {
              final question = q.text.trim();
              final answer = a.text.trim();
              if (question.isEmpty || answer.isEmpty) return;
              Navigator.pop(ctx);
              if (existing != null && existing.learned) {
                final hit = await _salonRef
                    .collection('botKnowledge')
                    .where('question', isEqualTo: existing.question)
                    .limit(1)
                    .get();
                if (hit.docs.isNotEmpty) await hit.docs.first.reference.update({'question': question, 'answer': answer});
                return;
              }
              final list = [...faqBase];
              final i = existing == null ? -1 : list.indexWhere((m) => m['question'] == existing.question);
              final entry = {
                'id': i >= 0 ? (list[i]['id'] ?? DateTime.now().millisecondsSinceEpoch.toString()) : DateTime.now().millisecondsSinceEpoch.toString(),
                'question': question,
                'answer': answer,
              };
              if (i >= 0) {
                list[i] = entry;
              } else {
                list.add(entry);
              }
              await _update({'botConfig.faqBase': list});
            }),
            if (existing != null) ...[
              const SizedBox(height: 8),
              SoftButton(_tr('common_delete', 'Supprimer'), onTap: () async {
                Navigator.pop(ctx);
                if (existing.learned) {
                  final hit = await _salonRef
                      .collection('botKnowledge')
                      .where('question', isEqualTo: existing.question)
                      .limit(1)
                      .get();
                  if (hit.docs.isNotEmpty) await hit.docs.first.reference.delete();
                  return;
                }
                await _update({
                  'botConfig.faqBase': faqBase.where((m) => m['question'] != existing.question).toList(),
                });
              }),
            ],
          ],
        ),
      ),
    );
  }

  // ── Build ──────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _salon,
      builder: (context, salonSnap) {
        final salon = salonSnap.data?.data();
        if (salon == null) {
          return const Scaffold(backgroundColor: AppColors.cream, body: Center(child: CircularProgressIndicator()));
        }
        // The server took over (« connecting » or « connected »): drop the local flag.
        final waStatus = ((salon['wa'] as Map?)?['status']) as String?;
        if (_connecting && (waStatus == 'connecting' || waStatus == 'connected')) {
          _connecting = false;
        }
        final cfg = (salon['botConfig'] as Map?)?.cast<String, dynamic>() ?? const {};
        final faqBase = (cfg['faqBase'] is List)
            ? (cfg['faqBase'] as List).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList()
            : <Map<String, dynamic>>[];
        return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: _convs,
          builder: (context, convSnap) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: _learned,
            builder: (context, learnedSnap) => FutureBuilder<int>(
              future: _botRdv,
              builder: (context, rdv) {
                final state = _state(salon, convSnap.data?.docs ?? const [], learnedSnap.data?.docs ?? const [], rdv.data ?? 0);
                final platform = _digits((((salon['wa'] as Map?)?['platformPhone']) as String?) ?? '');
                return ZaynaView(
                  state: state,
                  onActivate: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const OwnerSubscriptionScreen())),
                  onConnect: _connect,
                  onReopenWindow: _connect,
                  onReconnect: _connect,
                  onDisconnect: _disconnect,
                  onDownloadWhatsAppBusiness: () => _open(
                    !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS
                        ? 'https://apps.apple.com/app/whatsapp-business/id1386412706'
                        : 'https://play.google.com/store/apps/details?id=com.whatsapp.w4b',
                  ),
                  onWriteZayna: platform.isEmpty ? null : () => _open('https://wa.me/$platform'),
                  onTogglePause: (v) => _update({'botConfig.paused': v}),
                  onRetreatChanged: (h) => _update({'botConfig.humanTakeoverHours': h}),
                  onOpenWhatsAppManager: () => _open('https://business.facebook.com/wa/manage/home/'),
                  onOpenMetaBilling: () => _open('https://business.facebook.com/billing_hub/'),
                  onOpenConversation: (c) {
                    final digits = _digits(c.name);
                    if (digits.length >= 9) _open('https://wa.me/$digits');
                  },
                  onToneChanged: (i) => _update({'botConfig.tone': _kTones[i]}),
                  onMessageLimitChanged: (n) => _update({
                    'botConfig.clientDailyCap.enabled': true,
                    'botConfig.clientDailyCap.messagesPerDay': n,
                  }),
                  onTransferCaseChanged: (i, selected) =>
                      _update({'botConfig.escalationCases.${_kEscalationKeys[i]}': selected}),
                  onToggleChanged: (t, v) => _update({'botConfig.proactiveOptIn.${_kAutoKeys[t]}': v}),
                  onAllergensChanged: (text) {
                    _allergensDebounce?.cancel();
                    _allergensDebounce = Timer(const Duration(milliseconds: 900), () {
                      final list = text
                          .split(RegExp(r'[\n,]'))
                          .map((e) => e.trim())
                          .where((e) => e.isNotEmpty)
                          .toList();
                      _update({'botConfig.allergens': list});
                    });
                  },
                  onAddFaq: () => _openFaqEditor(faqBase: faqBase),
                  onEditFaq: (f) => _openFaqEditor(existing: f, faqBase: faqBase),
                );
              },
            ),
          ),
        );
      },
    );
  }
}
