// Écran « Assistante Zayna » — nouveau Zayna (Meta Cloud API, numéro du
// salon connecté par Embedded Signup). Généré par Claude Design (option A,
// projet « Mon Salon Pro », 2026-11-26) puis adapté à l'app : textes via
// AppLocalizations (clés `zw.*`, 4 langues), pas d'état de démo, pas de
// Riverpod. Les données et actions réelles sont branchées dans
// zayna_page.dart.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/app_localizations.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';
import '../../widgets/ds/responsive.dart';
import '../../widgets/ds/ui.dart';

/// ---------- Modèle ----------

/// État de la connexion WhatsApp du salon.
enum ZaynaStatus { notBusiness, notConnected, connecting, preparing, active, disconnected }

enum ZaynaDisconnectReason { inactive14Days, removedFromApp, numberChanged }

/// Interrupteurs de l'onglet Automatisations.
enum ZaynaToggle { birthday, reactivation, googleReview, freedSlot }

enum ZaynaConvStatus { inProgress, transferred, done }

class ZaynaConversation {
  const ZaynaConversation({required this.name, required this.lastMessage, required this.timeLabel, required this.status});
  final String name, lastMessage, timeLabel;
  final ZaynaConvStatus status;
}

class ZaynaFaq {
  const ZaynaFaq(this.question, this.answer, {this.learned = false});
  final String question, answer;
  final bool learned;
}

/// Tout ce que l'écran affiche. Valeurs par défaut = données de la maquette.
class ZaynaState {
  const ZaynaState({
    this.status = ZaynaStatus.active,
    this.salonName = 'Dar Karima',
    this.displayPhone = '+212 6 12 34 56 78',
    this.waLink = 'wa.me/212612345678',
    this.zaynaPhone = '+212 5 20 00 12 34',
    this.templatesReady = 3,
    this.templatesTotal = 16,
    this.paymentIssue = false,
    this.disconnectReason = ZaynaDisconnectReason.inactive14Days,
    this.retreatHours = 12,
    this.paused = false,
    this.messagesThisMonth = 640,
    this.appointmentsByZayna = 23,
    this.metaAccountName = 'Dar Karima Beauté',
    this.connectedOn = '25 nov. 2026',
    this.tone = 0,
    this.messageLimitPerDay = 20,
    this.transferCases = const {0, 1, 2},
    this.transferLabels = const [],
    this.enabled = const {ZaynaToggle.birthday, ZaynaToggle.reactivation, ZaynaToggle.googleReview},
    this.allergens = "Colorations sans ammoniaque disponibles. Test d'allergie conseillé 48 h avant une première coloration.",
    this.faq = const [
      ZaynaFaq('Acceptez-vous les enfants ?', 'Oui, coupe enfant dès 4 ans.'),
      ZaynaFaq('Y a-t-il un parking ?', 'Parking public à 50 m, rue Ibnou Mounir.'),
      ZaynaFaq('Faites-vous les extensions de cils ?', 'Non, pas pour le moment.', learned: true),
    ],
    this.conversations = const [
      ZaynaConversation(name: 'Sofia El Amrani', lastMessage: 'Samedi 15h avec Salma, ça vous va ?', timeLabel: 'il y a 18 min', status: ZaynaConvStatus.inProgress),
      ZaynaConversation(name: 'Nadia Benali', lastMessage: 'Je voudrais un lissage sur mesure pour mon mariage.', timeLabel: 'il y a 1 h', status: ZaynaConvStatus.transferred),
      ZaynaConversation(name: 'Yasmine Tazi', lastMessage: 'Merci, à jeudi !', timeLabel: 'hier', status: ZaynaConvStatus.done),
    ],
  });

  final ZaynaStatus status;
  final String salonName;

  /// Numéro WhatsApp Business du salon, lien wa.me à partager, numéro unique « Zayna · Mon Salon ».
  final String displayPhone, waLink, zaynaPhone;

  /// Messages d'anniversaire et de relance validés par Meta (état `preparing`).
  final int templatesReady, templatesTotal;

  /// Carte à ajouter dans WhatsApp Manager (bandeau ambre).
  final bool paymentIssue;
  final ZaynaDisconnectReason disconnectReason;

  /// Durée de retrait quand le salon répond lui-même : 2, 6, 12, 24 ou 48.
  final int retreatHours;
  final bool paused;
  final int messagesThisMonth, appointmentsByZayna;
  final String metaAccountName, connectedOn;

  /// 0 Chaleureux, 1 Professionnel, 2 Décontracté.
  final int tone;
  final int messageLimitPerDay;

  /// Index dans : Réclamation, Demande personnalisée, Question sans réponse, Demande de remboursement.
  final Set<int> transferCases;

  /// Libellés réels des cas de transfert (côté serveur) ; vide = ceux de la maquette.
  final List<String> transferLabels;
  final Set<ZaynaToggle> enabled;
  final String allergens;
  final List<ZaynaFaq> faq;
  final List<ZaynaConversation> conversations;

  bool get connected => status == ZaynaStatus.preparing || status == ZaynaStatus.active;

  ZaynaState copyWith({
    ZaynaStatus? status,
    String? salonName,
    String? displayPhone,
    String? waLink,
    String? zaynaPhone,
    int? templatesReady,
    int? templatesTotal,
    bool? paymentIssue,
    ZaynaDisconnectReason? disconnectReason,
    int? retreatHours,
    bool? paused,
    int? messagesThisMonth,
    int? appointmentsByZayna,
    String? metaAccountName,
    String? connectedOn,
    int? tone,
    int? messageLimitPerDay,
    Set<int>? transferCases,
    List<String>? transferLabels,
    Set<ZaynaToggle>? enabled,
    String? allergens,
    List<ZaynaFaq>? faq,
    List<ZaynaConversation>? conversations,
  }) =>
      ZaynaState(
        status: status ?? this.status,
        salonName: salonName ?? this.salonName,
        displayPhone: displayPhone ?? this.displayPhone,
        waLink: waLink ?? this.waLink,
        zaynaPhone: zaynaPhone ?? this.zaynaPhone,
        templatesReady: templatesReady ?? this.templatesReady,
        templatesTotal: templatesTotal ?? this.templatesTotal,
        paymentIssue: paymentIssue ?? this.paymentIssue,
        disconnectReason: disconnectReason ?? this.disconnectReason,
        retreatHours: retreatHours ?? this.retreatHours,
        paused: paused ?? this.paused,
        messagesThisMonth: messagesThisMonth ?? this.messagesThisMonth,
        appointmentsByZayna: appointmentsByZayna ?? this.appointmentsByZayna,
        metaAccountName: metaAccountName ?? this.metaAccountName,
        connectedOn: connectedOn ?? this.connectedOn,
        tone: tone ?? this.tone,
        messageLimitPerDay: messageLimitPerDay ?? this.messageLimitPerDay,
        transferCases: transferCases ?? this.transferCases,
        transferLabels: transferLabels ?? this.transferLabels,
        enabled: enabled ?? this.enabled,
        allergens: allergens ?? this.allergens,
        faq: faq ?? this.faq,
        conversations: conversations ?? this.conversations,
      );
}

/// ---------- Textes (FR + AR ; EN/ES à ajouter sur le même modèle) ----------

class _L {
  _L(this.context);
  final BuildContext context;
  bool get ar => Localizations.localeOf(context).languageCode == 'ar';
  String call(String k) {
    final v = AppLocalizations.of(context)?.tr('zw.$k');
    return (v == null || v == 'zw.$k') ? (_frText[k] ?? k) : v;
  }
  String hours(int n) => this('hours').replaceFirst('{n}', '$n');
}

const _frText = <String, String>{
  'demo0': 'Bonjour, vous avez une place samedi pour un brushing ?',
  'demo1': 'Bonjour Sofia ! Samedi 15h avec Salma, ça vous va ?',
  'demo2': 'Parfait, merci !',
  'demo3': "C'est réservé. À samedi !",
  'title': 'Assistante Zayna',
  'pause': "Pause d'urgence",
  'pauseSub': 'Zayna arrête de répondre immédiatement',
  'connectTitle': 'Connectez votre WhatsApp',
  'connectText': 'Zayna répondra sur votre numéro WhatsApp Business, vous gardez votre app et pouvez répondre vous-même à tout moment.',
  'step1': 'Ouvrir la fenêtre Meta',
  'step2': 'Choisir votre numéro WhatsApp Business',
  'step3': 'Valider le code dans votre app WhatsApp Business',
  'before': 'Avant de commencer',
  'before1b': "L'app WhatsApp Business à jour",
  'before1': " sur le téléphone du salon. Si vous utilisez WhatsApp normal, passez à WhatsApp Business : c'est gratuit et vous gardez vos discussions.",
  'before2b': 'Un compte Facebook.',
  'connect': 'Connecter mon WhatsApp',
  'noWab': "Je n'ai pas WhatsApp Business",
  'waitTitle': 'Terminez la connexion dans votre navigateur',
  'waitText': 'Cet écran se met à jour tout seul.',
  'reopen': 'Rouvrir la fenêtre',
  'answersOn': 'Zayna répond sur',
  'connected': 'Connecté',
  'templates': "Messages d'anniversaire et de relance en validation chez Meta",
  'ready': '{a}/{b} prêts',
  'already': 'Zayna répond déjà à vos clientes.',
  'retreatLine': 'Vous pouvez toujours répondre depuis votre app WhatsApp Business : Zayna se met en retrait {d} sur la conversation.',
  'hours': '{n} h',
  'copy': 'Copier',
  'copied': 'Copié',
  'linkCopied': 'Lien copié',
  'payText': "Ajoutez une carte dans WhatsApp Manager pour envoyer les messages d'anniversaire et de relance, et au-delà de 1 000 messages par mois.",
  'payBtn': 'Ouvrir WhatsApp Manager ↗',
  'off': 'Zayna ne répond plus.',
  'reason0': "WhatsApp Business n'a pas été ouvert depuis 14 jours",
  'reason1': "Le numéro a été déconnecté depuis l'app",
  'reason2': 'Le numéro a changé',
  'reconnect': 'Reconnecter mon WhatsApp',
  'talk': 'Parler à Zayna',
  'talkText': 'Posez vos questions à Zayna et recevez ses alertes sur WhatsApp',
  'zaynaNumber': 'Zayna · Mon Salon',
  'write': 'Écrire à Zayna',
  'costs': 'WhatsApp & coûts',
  'sent': 'Messages envoyés par Zayna ce mois',
  'costsText': 'WhatsApp est payé à Meta par votre salon : 1 000 messages gratuits par mois, puis tarif Meta.',
  'billing': 'Voir ma facturation sur Meta ↗',
  'rdv': 'RDV pris par Zayna',
  'account': 'Compte WhatsApp',
  'number': 'Numéro connecté',
  'metaAccount': 'Compte Meta : ',
  'since': 'Connecté le ',
  'disconnect': 'Déconnecter',
  'discTitle': 'Déconnecter votre WhatsApp ?',
  'discText': 'Zayna ne répondra plus à vos clientes. La déconnexion se termine dans votre app WhatsApp Business :',
  'discPath': 'Réglages → Compte → Business Platform',
  'cancel': 'Annuler',
  'helpText': "Passez à WhatsApp Business : c'est gratuit et vous gardez vos discussions.",
  'help1': 'Téléchargez WhatsApp Business sur le téléphone du salon.',
  'help2': 'Ouvrez-la avec le numéro du salon : vos discussions sont reprises.',
  'help3': 'Revenez ici et touchez « Connecter mon WhatsApp ».',
  'download': 'Télécharger WhatsApp Business ↗',
  'close': 'Fermer',
  'tab0': 'Comportement',
  'tab1': 'Automatisations',
  'tab2': 'Connaissances',
  'tone': 'Ton',
  'tone0': 'Chaleureux',
  'tone1': 'Professionnel',
  'tone2': 'Décontracté',
  'limit': 'Limite de messages par cliente',
  'perDay': '{n} / jour',
  'self': 'Quand vous répondez vous-même',
  'new': 'Nouveau',
  'selfText': 'Zayna se met en retrait sur la conversation pendant :',
  'transfer': 'Cas de transfert vers vous',
  'transferText': 'Zayna vous transfère la conversation dans ces cas.',
  'case0': 'Réclamation',
  'case1': 'Demande personnalisée',
  'case2': 'Question sans réponse',
  'case3': 'Demande de remboursement',
  'always': 'Zayna prend les rendez-vous, donne vos prix et envoie votre lien de réservation.',
  'auto0': 'Anniversaire',
  'auto0s': "Message le jour de l'anniversaire de la cliente",
  'auto1': 'Réactivation',
  'auto1s': 'Relance après 60 jours sans visite',
  'auto2': 'Avis Google',
  'auto2s': "Demande d'avis après le rendez-vous",
  'auto3': 'Place libérée',
  'auto3s': 'Prévient les clientes quand un créneau se libère',
  'allergens': 'Allergènes',
  'faq': 'FAQ',
  'add': '+ Ajouter',
  'learnedTitle': 'FAQ apprise',
  'learnedText': 'Réponses que vous avez données lors des transferts.',
  'learned': 'Apprise',
  'convs': 'Dernières conversations',
  'st0': 'En cours',
  'st1': 'Transférée au salon',
  'st2': 'Terminée',
  'openConv': 'Ouvrir la conversation',
  'online': 'en ligne',
  'cap0': 'Prend les rendez-vous',
  'cap0s': 'Propose les créneaux libres et réserve directement dans votre agenda.',
  'cap1': 'Répond 24 h/24',
  'cap1s': 'Prix, horaires, adresse : vos clientes ont une réponse immédiate sur WhatsApp.',
  'cap2': 'Relance vos clientes',
  'cap2s': 'Anniversaires, clientes inactives, avis Google.',
  'price': 'Forfait Business · 199 MAD / mois',
  'activate': 'Activer Zayna',
  'metaLine': 'WhatsApp est payé directement à Meta par votre salon : 1 000 messages gratuits par mois',
};



/// ---------- Écran ----------

/// Assistante Zayna : présentation (hors Business) ou réglages (Business), un seul écran piloté par [ZaynaState].
///
/// Avec [state] : l'écran affiche ces données et remonte chaque action par callback.
/// Sans [state] : données de la maquette, modifiées localement (démo).
class ZaynaView extends StatefulWidget {
  const ZaynaView({
    super.key,
    this.state,
    this.onActivate,
    this.onConnect,
    this.onReopenWindow,
    this.onReconnect,
    this.onDisconnect,
    this.onHelpNoBusiness,
    this.onDownloadWhatsAppBusiness,
    this.onWriteZayna,
    this.onCopyLink,
    this.onTogglePause,
    this.onRetreatChanged,
    this.onOpenWhatsAppManager,
    this.onOpenMetaBilling,
    this.onOpenConversation,
    this.onToneChanged,
    this.onMessageLimitChanged,
    this.onTransferCaseChanged,
    this.onToggleChanged,
    this.onAllergensChanged,
    this.onAddFaq,
    this.onEditFaq,
  });

  final ZaynaState? state;

  /// Hors Business : « Activer Zayna » (par défaut : ouvre le paiement du forfait Business).
  final VoidCallback? onActivate;

  /// Ouvre la page web de connexion (monsalon.web.app) dans le navigateur.
  final VoidCallback? onConnect, onReopenWindow, onReconnect;

  /// Appelé après confirmation dans la feuille « Déconnecter ».
  final VoidCallback? onDisconnect;

  /// Par défaut : ouvre la feuille d'aide intégrée.
  final VoidCallback? onHelpNoBusiness;
  final VoidCallback? onDownloadWhatsAppBusiness;

  /// Ouvre WhatsApp sur le numéro « Zayna · Mon Salon ».
  final VoidCallback? onWriteZayna;

  /// Le lien est déjà copié dans le presse-papiers quand ce callback est appelé.
  final VoidCallback? onCopyLink;
  final ValueChanged<bool>? onTogglePause;
  final ValueChanged<int>? onRetreatChanged;
  final VoidCallback? onOpenWhatsAppManager, onOpenMetaBilling;

  /// Conversation « Transférée au salon » : ouvre l'app WhatsApp Business.
  final ValueChanged<ZaynaConversation>? onOpenConversation;
  final ValueChanged<int>? onToneChanged, onMessageLimitChanged;
  final void Function(int index, bool selected)? onTransferCaseChanged;
  final void Function(ZaynaToggle toggle, bool value)? onToggleChanged;
  final ValueChanged<String>? onAllergensChanged;
  final VoidCallback? onAddFaq;
  final ValueChanged<ZaynaFaq>? onEditFaq;

  @override
  State<ZaynaView> createState() => _ZaynaViewState();
}

class _ZaynaViewState extends State<ZaynaView> {
  static const _retreats = [2, 6, 12, 24, 48];

  late ZaynaState _local = const ZaynaState();
  int _tab = 0;
  bool _copied = false;

  ZaynaState get _s => widget.state ?? _local;

  /// Mode démo uniquement : applique le changement en local.
  void _set(ZaynaState Function(ZaynaState) f) {
    if (widget.state == null) setState(() => _local = f(_local));
  }

  // ----- Actions -----

  void _connect() {
    _set((s) => s.copyWith(status: ZaynaStatus.connecting));
    widget.onConnect?.call();
  }

  void _reconnect() {
    _set((s) => s.copyWith(status: ZaynaStatus.connecting));
    widget.onReconnect?.call();
  }

  void _pause(bool v) {
    _set((s) => s.copyWith(paused: v));
    widget.onTogglePause?.call(v);
  }

  void _retreat(int h) {
    _set((s) => s.copyWith(retreatHours: h));
    widget.onRetreatChanged?.call(h);
  }

  void _toggle(ZaynaToggle t, bool v) {
    _set((s) => s.copyWith(enabled: v ? {...s.enabled, t} : s.enabled.difference({t})));
    widget.onToggleChanged?.call(t, v);
  }

  void _limit(int n) {
    final v = n.clamp(5, 50);
    _set((s) => s.copyWith(messageLimitPerDay: v));
    widget.onMessageLimitChanged?.call(v);
  }

  Future<void> _copyLink(_L l) async {
    await Clipboard.setData(ClipboardData(text: 'https://${_s.waLink}'));
    if (!mounted) return;
    setState(() => _copied = true);
    showToast(context, l('linkCopied'));
    widget.onCopyLink?.call();
    Future.delayed(const Duration(milliseconds: 1500), () => mounted ? setState(() => _copied = false) : null);
  }

  /// Feuille en bas sur téléphone, boîte centrée sur tablette.
  Future<T?> _sheet<T>(_L l, String title, Widget Function(BuildContext) builder) {
    final dir = l.ar ? TextDirection.rtl : TextDirection.ltr;
    if (!isTablet(context)) return showContentSheet<T>(context, title: title, child: Builder(builder: (ctx) => Directionality(textDirection: dir, child: builder(ctx))));
    return showDialog<T>(
      context: context,
      builder: (ctx) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Directionality(
              textDirection: dir,
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [Text(title, style: AppText.title(24)), const SizedBox(height: 14), builder(ctx)]),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _confirmDisconnect(_L l) async {
    final ok = await _sheet<bool>(
      l,
      l('discTitle'),
      (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text(l('discText'), style: AppText.body(14, c: AppColors.textMuted, h: 1.55)),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(color: AppColors.beige, borderRadius: BorderRadius.circular(16)),
          child: Text(l('discPath'), style: AppText.body(14.5, w: FontWeight.w700, h: 1.4)),
        ),
        const SizedBox(height: 18),
        PrimaryButton(l('disconnect'), color: AppColors.redFg, height: 52, onTap: () => Navigator.pop(ctx, true)),
        const SizedBox(height: 8),
        SoftButton(l('cancel'), onTap: () => Navigator.pop(ctx, false)),
      ]),
    );
    if (ok != true) return;
    _set((s) => s.copyWith(status: ZaynaStatus.notConnected));
    widget.onDisconnect?.call();
  }

  void _help(_L l) {
    if (widget.onHelpNoBusiness != null) return widget.onHelpNoBusiness!();
    _sheet<void>(
      l,
      l('noWab'),
      (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text(l('helpText'), style: AppText.body(14, c: AppColors.textMuted, h: 1.55)),
        for (var i = 1; i <= 3; i++)
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(width: 28, height: 28, alignment: Alignment.center, decoration: const BoxDecoration(color: AppColors.greenLight, shape: BoxShape.circle), child: Text('$i', style: AppText.body(13, w: FontWeight.w800, c: AppColors.greenOk))),
              const SizedBox(width: 12),
              Expanded(child: Padding(padding: const EdgeInsets.only(top: 4), child: Text(l('help$i'), style: AppText.body(14, h: 1.45)))),
            ]),
          ),
        const SizedBox(height: 18),
        PrimaryButton(l('download'), height: 52, onTap: widget.onDownloadWhatsAppBusiness),
        const SizedBox(height: 8),
        SoftButton(l('close'), onTap: () => Navigator.pop(ctx)),
      ]),
    );
  }

  // ----- Petits éléments -----

  /// Numéros et liens : toujours de gauche à droite.
  Widget _ltr(String text, TextStyle style) => Text(text, textDirection: TextDirection.ltr, style: style);

  Widget _zaynaAvatar(double size, {bool online = false}) => Stack(clipBehavior: Clip.none, children: [
        Container(width: size, height: size, decoration: const BoxDecoration(color: AppColors.greenDark, shape: BoxShape.circle), child: Icon(Icons.auto_awesome, color: AppColors.greenMint, size: size * .45)),
        if (online) PositionedDirectional(end: 0, bottom: 0, child: Container(width: 14, height: 14, decoration: BoxDecoration(color: const Color(0xFF5BAA4A), shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 2)))),
      ]);

  /// Phrase avec un passage en gras à la place de `{d}`.
  Widget _rich(String tpl, String bold) {
    final p = tpl.split('{d}');
    return Text.rich(TextSpan(style: AppText.body(13, c: AppColors.textMuted, h: 1.5), children: [
      TextSpan(text: p.first),
      TextSpan(text: bold, style: AppText.body(13, w: FontWeight.w700, h: 1.5)),
      if (p.length > 1) TextSpan(text: p[1]),
    ]));
  }

  Widget _tog(_L l, String key, ZaynaToggle t) =>
      ListRow(padding: const EdgeInsets.symmetric(vertical: 6), title: l(key), subtitle: l('${key}s'), trailing: AppToggle(value: _s.enabled.contains(t), onChanged: (v) => _toggle(t, v)));

  Widget _pauseRow(_L l) => Row(children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(l('pause'), style: AppText.body(14, w: FontWeight.w700, c: AppColors.redFg)), const SizedBox(height: 1), Text(l('pauseSub'), style: AppText.muted(12))])),
        const SizedBox(width: 10),
        AppToggle(value: _s.paused, activeColor: AppColors.redDot, onChanged: _pause),
      ]);

  List<Widget> _gap(List<Widget> items, [double gap = 16]) => [
        for (var i = 0; i < items.length; i++) ...[if (i > 0) SizedBox(height: gap), items[i]]
      ];

  // ----- En-tête d'écran -----

  Widget _title(_L l, bool tablet, {bool business = true}) => Row(children: [
        if (!tablet) ...[RoundIconButton(icon: l.ar ? Icons.chevron_right_rounded : Icons.chevron_left_rounded, onTap: () => Navigator.maybePop(context)), const SizedBox(width: 12)],
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(l('title'), style: AppText.title(tablet ? 32 : 26), maxLines: 1, overflow: TextOverflow.ellipsis),
            if (business) Text('Business', style: AppText.body(13, w: FontWeight.w600, c: AppColors.textMuted)),
          ]),
        ),
        // Tablette : pause d'urgence à droite de l'en-tête.
        if (tablet && business && _s.connected)
          Container(
            width: 340,
            height: 56,
            padding: const EdgeInsetsDirectional.only(start: 20, end: 14),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(28), border: Border.all(color: const Color(0xFFF0CFC7))),
            child: _pauseRow(l),
          ),
      ]);

  // ----- États de l'en-tête Zayna -----

  // 1. Non connecté
  Widget _connectCard(_L l) {
    Widget check(String bold, [String rest = '']) => Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Padding(padding: EdgeInsets.only(top: 2), child: Icon(Icons.check_rounded, size: 15, color: AppColors.green)),
            const SizedBox(width: 8),
            Expanded(child: Text.rich(TextSpan(style: AppText.body(13, h: 1.45), children: [TextSpan(text: bold, style: AppText.body(13, w: FontWeight.w700, h: 1.45)), TextSpan(text: rest)]))),
          ]),
        );
    const icons = [Icons.language_rounded, Icons.phone_iphone_rounded, Icons.key_rounded];
    return AppCard(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(l('connectTitle'), style: AppText.title(24)),
        const SizedBox(height: 6),
        Text(l('connectText'), style: AppText.body(13.5, c: AppColors.textMuted, h: 1.5)),
        const SizedBox(height: 4),
        for (var i = 0; i < 3; i++)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Row(children: [
              IconTile(icons[i], bg: AppColors.greenSoft, fg: AppColors.greenOk, size: 40),
              const SizedBox(width: 12),
              Expanded(child: Text.rich(TextSpan(style: AppText.body(14, w: FontWeight.w700, h: 1.35), children: [TextSpan(text: '${i + 1}. ', style: AppText.body(14, w: FontWeight.w700, c: AppColors.green, h: 1.35)), TextSpan(text: l('step${i + 1}'))]))),
            ]),
          ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(color: AppColors.beige, borderRadius: BorderRadius.circular(16)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(l('before').toUpperCase(), style: AppText.label()),
            check(l('before1b'), l('before1')),
            check(l('before2b')),
          ]),
        ),
        const SizedBox(height: 14),
        PrimaryButton(l('connect'), onTap: _connect),
        Center(child: LinkText(l('noWab'), color: AppColors.textMuted, onTap: () => _help(l))),
      ]),
    );
  }

  // 2. Connexion en cours
  Widget _waitCard(_L l) => AppCard(
        padding: const EdgeInsets.fromLTRB(20, 28, 20, 20),
        child: Column(children: [
          const SizedBox(width: 30, height: 30, child: CircularProgressIndicator(strokeWidth: 3, color: AppColors.green, backgroundColor: AppColors.border)),
          const SizedBox(height: 14),
          Text(l('waitTitle'), textAlign: TextAlign.center, style: AppText.body(16, w: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(l('waitText'), textAlign: TextAlign.center, style: AppText.muted(13.5)),
          const SizedBox(height: 14),
          SoftButton(l('reopen'), height: 46, expand: false, onTap: widget.onReopenWindow),
        ]),
      );

  // 3 et 4. Connecté (en préparation / actif)
  Widget _statusCard(_L l, bool tablet) {
    final s = _s;
    final preparing = s.status == ZaynaStatus.preparing;
    return AppCard(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          _zaynaAvatar(44, online: true),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l('answersOn'), style: AppText.body(12.5, w: FontWeight.w600, c: AppColors.textMuted)),
              FittedBox(fit: BoxFit.scaleDown, child: _ltr(s.displayPhone, AppText.body(15.5, w: FontWeight.w800))),
            ]),
          ),
          const SizedBox(width: 8),
          Pill(l('connected'), bg: AppColors.greenLight, fg: AppColors.greenOk, icon: Icons.check_rounded, height: 26),
        ]),
        const SizedBox(height: 12),
        if (preparing)
          Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: BoxDecoration(color: AppColors.beige, borderRadius: BorderRadius.circular(16)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: Text(l('templates'), style: AppText.body(13, w: FontWeight.w600, h: 1.45))),
                const SizedBox(width: 10),
                Text(l('ready').replaceFirst('{a}', '${s.templatesReady}').replaceFirst('{b}', '${s.templatesTotal}'), style: AppText.body(13, w: FontWeight.w800)),
              ]),
              const SizedBox(height: 8),
              ProgressBar(s.templatesTotal == 0 ? 0 : s.templatesReady / s.templatesTotal, height: 6, bg: AppColors.border),
              const SizedBox(height: 8),
              Text(l('already'), style: AppText.body(12.5, w: FontWeight.w700, c: AppColors.greenOk)),
            ]),
          )
        else ...[
          _rich(l('retreatLine'), l.hours(s.retreatHours)),
          const SizedBox(height: 12),
          Container(
            height: 44,
            padding: const EdgeInsetsDirectional.only(start: 14, end: 5),
            decoration: BoxDecoration(color: AppColors.cream, borderRadius: BorderRadius.circular(22)),
            child: Row(children: [
              Expanded(child: Align(alignment: AlignmentDirectional.centerStart, child: _ltr(s.waLink, AppText.body(13, w: FontWeight.w700, c: AppColors.greenOk)))),
              PrimaryButton(_copied ? l('copied') : l('copy'), icon: _copied ? Icons.check_rounded : Icons.copy_rounded, height: 34, expand: false, onTap: () => _copyLink(l)),
            ]),
          ),
        ],
        if (!tablet) ...[
          const SizedBox(height: 12),
          const Divider(height: 1, thickness: 1, color: AppColors.divider),
          const SizedBox(height: 10),
          _pauseRow(l),
        ],
      ]),
    );
  }

  // 5. Paiement à ajouter chez Meta
  Widget _payBanner(_L l) => Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        decoration: BoxDecoration(color: AppColors.amberBg, borderRadius: BorderRadius.circular(AppRadius.card), border: Border.all(color: const Color(0xFFEFD9AE))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.credit_card_rounded, size: 20, color: AppColors.amberFg),
            const SizedBox(width: 10),
            Expanded(child: Text(l('payText'), style: AppText.body(13.5, w: FontWeight.w600, c: AppColors.amberFg, h: 1.45))),
          ]),
          const SizedBox(height: 12),
          PrimaryButton(l('payBtn'), color: AppColors.amberFg, height: 44, onTap: widget.onOpenWhatsAppManager),
        ]),
      );

  // 6. Déconnecté
  Widget _offBanner(_L l) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: AppColors.redBg, borderRadius: BorderRadius.circular(AppRadius.card), border: Border.all(color: const Color(0xFFEBC9C2))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(width: 40, height: 40, decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle), child: const Icon(Icons.wifi_off_rounded, size: 19, color: AppColors.redFg)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(l('reason${_s.disconnectReason.index}'), style: AppText.body(15, w: FontWeight.w800, c: AppColors.redFg, h: 1.3)),
                const SizedBox(height: 3),
                Text(l('off'), style: AppText.body(13.5, w: FontWeight.w600, c: AppColors.redFg)),
              ]),
            ),
          ]),
          const SizedBox(height: 12),
          PrimaryButton(l('reconnect'), color: AppColors.redFg, height: 48, onTap: _reconnect),
        ]),
      );

  // ----- Nouvelles cartes -----

  // A. Parler à Zayna
  Widget _talkCard(_L l) => AppCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            _zaynaAvatar(52),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(l('talk'), style: AppText.body(16, w: FontWeight.w800)), const SizedBox(height: 2), Text(l('talkText'), style: AppText.body(13, c: AppColors.textMuted, h: 1.4))])),
          ]),
          const SizedBox(height: 12),
          Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(color: AppColors.beige, borderRadius: BorderRadius.circular(14)),
            child: Row(children: [
              Expanded(child: Text(l('zaynaNumber'), style: AppText.body(13, w: FontWeight.w600, c: AppColors.textMuted))),
              _ltr(_s.zaynaPhone, AppText.body(13.5, w: FontWeight.w700)),
            ]),
          ),
          const SizedBox(height: 12),
          PrimaryButton(l('write'), icon: Icons.chat_bubble_outline, color: AppColors.whatsapp, height: 48, onTap: widget.onWriteZayna),
        ]),
      );

  // B. WhatsApp & coûts
  Widget _costsCard(_L l) => AppCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(l('costs').toUpperCase(), style: AppText.label()),
          const SizedBox(height: 12),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(child: Text(l('sent'), style: AppText.body(14, w: FontWeight.w700, h: 1.35))),
            const SizedBox(width: 12),
            Text('${_s.messagesThisMonth}', style: AppText.display(32)),
          ]),
          const SizedBox(height: 12),
          Text(l('costsText'), style: AppText.body(13, c: AppColors.textMuted, h: 1.5)),
          Align(alignment: AlignmentDirectional.centerStart, child: LinkText(l('billing'), onTap: widget.onOpenMetaBilling)),
          const Divider(height: 1, thickness: 1, color: AppColors.divider),
          const SizedBox(height: 12),
          Row(children: [
            const Icon(Icons.calendar_today_outlined, size: 16, color: AppColors.green),
            const SizedBox(width: 8),
            Expanded(child: Text(l('rdv'), style: AppText.body(14, w: FontWeight.w600))),
            Text('${_s.appointmentsByZayna}', style: AppText.body(16, w: FontWeight.w800)),
          ]),
        ]),
      );

  // C. Compte WhatsApp
  Widget _accountCard(_L l) {
    Widget kv(String k, String v) => Text.rich(TextSpan(style: AppText.body(13, c: AppColors.textMuted, h: 1.45), children: [TextSpan(text: k), TextSpan(text: v, style: AppText.body(13, w: FontWeight.w700, h: 1.45))]));
    return AppCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(l('account').toUpperCase(), style: AppText.label()),
        const SizedBox(height: 10),
        Text(l('number'), style: AppText.body(12.5, w: FontWeight.w600, c: AppColors.textMuted)),
        const SizedBox(height: 2),
        _ltr(_s.displayPhone, AppText.body(17, w: FontWeight.w800)),
        const SizedBox(height: 10),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [kv(l('metaAccount'), _s.metaAccountName), kv(l('since'), _s.connectedOn)])),
          const SizedBox(width: 12),
          SoftButton(l('disconnect'), height: 44, expand: false, onTap: () => _confirmDisconnect(l)),
        ]),
      ]),
    );
  }

  // ----- Onglets -----

  Widget _tabs(_L l) {
    final s = _s;
    final body = switch (_tab) {
      0 => [
          AppCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(l('tone'), style: AppText.body(14.5, w: FontWeight.w700)),
            const SizedBox(height: 12),
            Row(children: [
              for (var i = 0; i < 3; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(child: _Choice(l('tone$i'), active: s.tone == i, onTap: () { _set((x) => x.copyWith(tone: i)); widget.onToneChanged?.call(i); })),
              ]
            ]),
          ])),
          AppCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(children: [
              Expanded(child: Text(l('limit'), style: AppText.body(13.5, w: FontWeight.w600, c: AppColors.textMuted))),
              RoundIconButton(icon: Icons.remove_rounded, bg: AppColors.beige, onTap: () => _limit(s.messageLimitPerDay - 5)),
              Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: Text(l('perDay').replaceFirst('{n}', '${s.messageLimitPerDay}'), style: AppText.body(14, w: FontWeight.w700))),
              RoundIconButton(icon: Icons.add_rounded, bg: AppColors.beige, onTap: () => _limit(s.messageLimitPerDay + 5)),
            ]),
          ),
          // Nouveau réglage : durée de retrait quand le salon répond lui-même.
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(AppRadius.card), border: Border.all(color: const Color(0xFFBFD3B5), width: 1.5), boxShadow: AppShadows.card),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [Expanded(child: Text(l('self'), style: AppText.body(14.5, w: FontWeight.w700))), Pill(l('new'), bg: AppColors.greenLight, fg: AppColors.greenOk, height: 22)]),
              const SizedBox(height: 6),
              Text(l('selfText'), style: AppText.body(12.5, c: AppColors.textMuted, h: 1.45)),
              const SizedBox(height: 12),
              Row(children: [
                for (final (i, h) in _retreats.indexed) ...[
                  if (i > 0) const SizedBox(width: 6),
                  Expanded(child: _Choice(l.hours(h), active: s.retreatHours == h, height: 44, onTap: () => _retreat(h))),
                ]
              ]),
            ]),
          ),
          AppCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(l('transfer'), style: AppText.body(14.5, w: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(l('transferText'), style: AppText.muted(12.5)),
            const SizedBox(height: 12),
            ChipRow(
              items: s.transferLabels.isNotEmpty ? s.transferLabels : [for (var i = 0; i < 4; i++) l('case$i')],
              selected: -1,
              multi: s.transferCases,
              scroll: false,
              onSelect: (i) {
                final on = !s.transferCases.contains(i);
                _set((x) => x.copyWith(transferCases: on ? {...x.transferCases, i} : x.transferCases.difference({i})));
                widget.onTransferCaseChanged?.call(i, on);
              },
            ),
          ])),
          // Fonctions obligatoires de Zayna : information seule, sans interrupteur.
          InfoBox(text: l('always'), icon: Icons.check_rounded),
        ],
      1 => [
          DividedList(padding: const EdgeInsets.symmetric(horizontal: 14), children: [
            _tog(l, 'auto0', ZaynaToggle.birthday),
            _tog(l, 'auto1', ZaynaToggle.reactivation),
            _tog(l, 'auto2', ZaynaToggle.googleReview),
            _tog(l, 'auto3', ZaynaToggle.freedSlot),
          ]),
        ],
      _ => [
          AppCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(l('allergens'), style: AppText.body(14.5, w: FontWeight.w700)),
            const SizedBox(height: 12),
            AppField(maxLines: 3, fill: AppColors.cream, initial: s.allergens, onChanged: widget.onAllergensChanged),
          ])),
          AppCard(padding: const EdgeInsets.fromLTRB(14, 8, 14, 4), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [Expanded(child: Text(l('faq'), style: AppText.body(14.5, w: FontWeight.w700))), LinkText(l('add'), onTap: widget.onAddFaq)]),
            for (final (i, f) in s.faq.where((f) => !f.learned).indexed) ...[
              if (i > 0) const Divider(height: 1, thickness: 1, color: AppColors.divider),
              _Faq(f, onTap: widget.onEditFaq == null ? null : () => widget.onEditFaq!(f)),
            ],
          ])),
          AppCard(padding: const EdgeInsets.fromLTRB(14, 14, 14, 4), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(l('learnedTitle'), style: AppText.body(14.5, w: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(l('learnedText'), style: AppText.muted(12.5)),
            const SizedBox(height: 8),
            for (final f in s.faq.where((f) => f.learned)) ...[
              const Divider(height: 1, thickness: 1, color: AppColors.divider),
              _Faq(f, learnedLabel: l('learned'), onTap: widget.onEditFaq == null ? null : () => widget.onEditFaq!(f)),
            ],
          ])),
        ],
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Segmented(items: [l('tab0'), l('tab1'), l('tab2')], selected: _tab, onSelect: (i) => setState(() => _tab = i)),
      const SizedBox(height: 16),
      ..._gap(body),
    ]);
  }

  // ----- Dernières conversations -----

  Widget _conversations(_L l) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionLabel(l('convs')),
        const SizedBox(height: 6),
        DividedList(padding: const EdgeInsets.symmetric(horizontal: 14), children: [
          for (final c in _s.conversations)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Avatar(c.name, size: 38),
                  const SizedBox(width: 10),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(c.name, style: AppText.body(14, w: FontWeight.w700)), Text(c.lastMessage, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.muted(12.5))])),
                  const SizedBox(width: 10),
                  Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    switch (c.status) {
                      ZaynaConvStatus.inProgress => Pill(l('st0'), bg: const Color(0xFFEFE9DD), fg: const Color(0xFF5E6B57)),
                      ZaynaConvStatus.transferred => Pill(l('st1'), bg: AppColors.amberBg, fg: AppColors.amberFg),
                      ZaynaConvStatus.done => Pill(l('st2'), bg: AppColors.greenLight, fg: AppColors.greenOk),
                    },
                    const SizedBox(height: 4),
                    Text(c.timeLabel, style: AppText.muted(11.5)),
                  ]),
                ]),
                // Transférée au salon : une seule action, ouvrir WhatsApp Business.
                if (c.status == ZaynaConvStatus.transferred) ...[
                  const SizedBox(height: 10),
                  PrimaryButton(l('openConv'), icon: Icons.chat_bubble_outline, color: AppColors.whatsapp, height: 44, onTap: widget.onOpenConversation == null ? null : () => widget.onOpenConversation!(c)),
                ],
              ]),
            ),
        ]),
      ]);

  // ----- Présentation (hors Business) -----

  Widget _presentation(_L l, bool tablet) {
    Widget cap(IconData i, String k) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            IconTile(i, bg: AppColors.greenSoft, fg: AppColors.greenOk),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(l(k), style: AppText.body(14.5, w: FontWeight.w700)), const SizedBox(height: 2), Text(l('${k}s'), style: AppText.body(12.5, c: AppColors.textMuted, h: 1.4))])),
          ]),
        );
    final chat = _ChatDemo(title: 'Zayna · ${_s.salonName}', online: l('online'), lines: [for (var i = 0; i < 4; i++) l('demo$i')]);
    final rest = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AppCard(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10), child: Column(children: [cap(Icons.calendar_today_outlined, 'cap0'), cap(Icons.chat_bubble_outline, 'cap1'), cap(Icons.notifications_none_rounded, 'cap2')])),
      const SizedBox(height: 16),
      Text(l('price'), textAlign: TextAlign.center, style: AppText.body(14, w: FontWeight.w700)),
      const SizedBox(height: 10),
      PrimaryButton(l('activate'), onTap: widget.onActivate),
      const SizedBox(height: 10),
      Text(l('metaLine'), textAlign: TextAlign.center, style: AppText.body(12.5, c: AppColors.textMuted, h: 1.45)),
    ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _title(l, tablet, business: false),
      SizedBox(height: tablet ? 24 : 16),
      if (tablet) Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(flex: 5, child: chat), const SizedBox(width: 28), Expanded(flex: 6, child: rest)]) else ...[chat, const SizedBox(height: 16), rest],
    ]);
  }

  // ----- Assemblage -----

  Widget _business(_L l, bool tablet) {
    final s = _s;
    final off = s.status == ZaynaStatus.disconnected;
    final waiting = s.status == ZaynaStatus.notConnected || s.status == ZaynaStatus.connecting;
    final header = switch (s.status) {
      ZaynaStatus.notConnected => _connectCard(l),
      ZaynaStatus.connecting => _waitCard(l),
      ZaynaStatus.disconnected => _offBanner(l),
      _ => _statusCard(l, tablet),
    };
    final top = <Widget>[
      if (s.paymentIssue && s.status == ZaynaStatus.active) _payBanner(l),
      header,
      if (s.connected || off) ...[_talkCard(l), _costsCard(l)],
    ];
    final settings = <Widget>[
      // Tant que le numéro n'est pas connecté, les réglages sont visibles mais inactifs.
      Opacity(opacity: waiting ? .5 : 1, child: IgnorePointer(ignoring: waiting, child: _tabs(l))),
      if (s.connected || off) _conversations(l),
    ];
    final account = s.connected ? _accountCard(l) : null;

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _title(l, tablet),
      SizedBox(height: tablet ? 24 : 16),
      if (tablet)
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(flex: 5, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _gap([...top, if (account != null) account]))),
          const SizedBox(width: 28),
          Expanded(flex: 6, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _gap(settings))),
        ])
      else
        ..._gap([...top, ...settings, if (account != null) account]),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final l = _L(context);
    final business = _s.status != ZaynaStatus.notBusiness;
    final tablet = isTablet(context);
    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        bottom: false,
        child: Directionality(
          textDirection: l.ar ? TextDirection.rtl : TextDirection.ltr,
          // Same side margins as the other Pro screens (16 phone / 24 tablet), and the page scrolls.
          child: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: EdgeInsets.fromLTRB(tablet ? 24 : 16, tablet ? 20 : 12, tablet ? 24 : 16, 40),
            child: MaxWidth(width: tablet ? 1100 : 720, child: business ? _business(l, tablet) : _presentation(l, tablet)),
          ),
        ),
      ),
    );
  }
}

/// ---------- Widgets privés ----------

/// Aperçu de conversation animé (présentation hors Business).
class _ChatDemo extends StatefulWidget {
  const _ChatDemo({required this.title, required this.online, required this.lines});
  final String title, online;

  /// 4 répliques traduites : cliente, Zayna, cliente, Zayna.
  final List<String> lines;
  @override
  State<_ChatDemo> createState() => _ChatDemoState();
}

class _ChatDemoState extends State<_ChatDemo> {
  List<(bool, String)> get _msgs => [
        for (var i = 0; i < widget.lines.length; i++) (i.isEven, widget.lines[i]),
      ];
  int _step = 1;
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(milliseconds: 1400), (_) => setState(() => _step = (_step + 1) % 10));
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shown = ((_step + 1) ~/ 2).clamp(0, 4);
    final typing = _step.isOdd && shown < 4 && !_msgs[shown].$1;
    return HeroCard(
      padding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 238),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Container(width: 36, height: 36, decoration: BoxDecoration(color: AppColors.cream.withOpacity(.1), shape: BoxShape.circle), child: const Icon(Icons.auto_awesome, size: 17, color: AppColors.greenMint)),
            const SizedBox(width: 10),
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(widget.title, style: AppText.body(14, w: FontWeight.w700, c: AppColors.cream)), Text(widget.online, style: AppText.body(11.5, c: AppColors.greenBar))]),
          ]),
          Divider(height: 21, color: AppColors.cream.withOpacity(.12)),
          for (final m in _msgs.take(shown))
            Align(
              alignment: m.$1 ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 260),
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(color: m.$1 ? const Color(0xFFDCEBD3) : AppColors.cream.withOpacity(.12), borderRadius: BorderRadius.circular(16)),
                child: Text(m.$2, style: AppText.body(13, c: m.$1 ? AppColors.greenDark : AppColors.cream, h: 1.45)),
              ),
            ),
          if (typing)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(color: AppColors.cream.withOpacity(.12), borderRadius: BorderRadius.circular(16)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  for (final o in const [1.0, .7, .4]) Container(width: 6, height: 6, margin: const EdgeInsets.symmetric(horizontal: 2), decoration: BoxDecoration(color: AppColors.greenMint.withOpacity(o), shape: BoxShape.circle)),
                ]),
              ),
            ),
        ]),
      ),
    );
  }
}

/// Choix en pilule à largeur égale (ton, durée de retrait).
class _Choice extends StatelessWidget {
  const _Choice(this.label, {required this.active, required this.onTap, this.height = 36});
  final String label;
  final bool active;
  final VoidCallback onTap;
  final double height;
  @override
  Widget build(BuildContext context) => Material(
        color: active ? AppColors.greenDark : Colors.white,
        shape: StadiumBorder(side: active ? BorderSide.none : const BorderSide(color: AppColors.border)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: SizedBox(
            height: height,
            child: Center(child: FittedBox(fit: BoxFit.scaleDown, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: Text(label, maxLines: 1, style: AppText.body(12.5, w: FontWeight.w700, c: active ? AppColors.cream : AppColors.greenDeep))))),
          ),
        ),
      );
}

class _Faq extends StatelessWidget {
  const _Faq(this.faq, {this.learnedLabel, this.onTap});
  final ZaynaFaq faq;
  final String? learnedLabel;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(faq.question, style: AppText.body(14, w: FontWeight.w700))),
              if (learnedLabel != null) ...[const SizedBox(width: 6), Pill(learnedLabel!, bg: AppColors.blueBg, fg: AppColors.blueFg, height: 22)],
            ]),
            const SizedBox(height: 4),
            Text(faq.answer, style: AppText.body(13, c: const Color(0xFF5E6B57), h: 1.45)),
          ]),
        ),
      );
}
