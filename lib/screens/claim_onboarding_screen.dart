// « C'est mon salon » — onboarding d'un salon qui revendique sa fiche
// (listings/{placeId}, importée de Google Maps). Maquette Claude Design
// « Onboarding Mon Salon Pro », option B (checklist) ; plan-seo.md §4.4.
//
// 1 Accueil (fiche + contacts reçus) → 2 WhatsApp (mobile / fixe / ancien
// numéro, puis CF claimListing) → 3 « Vérifiez vos informations » (blocs
// pré-remplis à valider d'un tap) → écrans existants Photos (step2) →
// Équipe (step5) → Prestations (step4, pré-remplies) → ClaimDoneScreen.
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/site_config.dart';
import '../services/app_localizations.dart';
import '../services/claim_intent.dart';
import '../services/onboarding_progress.dart';
import '../services/plan_config.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../widgets/country_phone_field.dart';
import '../widgets/ds/ui.dart';
import '../widgets/free_limit.dart' show kMonSalonWhatsapp;
import '../widgets/whatsapp_otp_dialog.dart';
import 'owner_onboarding_step1_screen.dart';
import 'owner_onboarding_step2_screen.dart';

String _t(BuildContext c, String k, String fb) =>
    AppLocalizations.of(c)?.tr(k) ?? fb;

const _dayKeys = ['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'];

class _Svc {
  _Svc({required this.name, required this.category, this.price, this.duration, this.selected = false});
  String name;
  String category;
  double? price;
  int? duration;
  bool selected;
}

class _Day {
  _Day(this.open, this.start, this.end);
  bool open;
  String start;
  String end;
}

class ClaimOnboardingScreen extends ConsumerStatefulWidget {
  const ClaimOnboardingScreen({super.key, required this.placeId, this.fromSignupCheck = false});
  final String placeId;
  /// Opened from « C'est votre salon ? » in the classic signup: « Ce n'est
  /// pas mon salon » goes back to that form (typed data kept).
  final bool fromSignupCheck;

  @override
  ConsumerState<ClaimOnboardingScreen> createState() => _ClaimOnboardingScreenState();
}

class _ClaimOnboardingScreenState extends ConsumerState<ClaimOnboardingScreen> {
  Map<String, dynamic>? _listing;
  bool _loading = true;
  bool _busy = false;
  int _step = 0; // 0 accueil, 1 WhatsApp, 2 vérification
  String _mode = 'mobile'; // mobile | fixed | oldNumber
  String? _typedWa;
  String? _provenWa;
  String _claimStatus = 'pending';

  // Bloc « Vérifiez vos informations »
  final _name = TextEditingController();
  final _address = TextEditingController();
  String _type = 'femme';
  final List<_Day> _days = List.generate(7, (_) => _Day(false, '09:00', '19:00'));
  final List<_Svc> _svcs = [];
  final Set<String> _ok = {}; // blocs validés : name, address, hours, services

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final snap = await FirebaseFirestore.instance.doc('listings/${widget.placeId}').get();
      final l = snap.data();
      if (l != null) {
        _name.text = (l['name'] ?? '') as String;
        _address.text = [l['address'], l['district']]
            .whereType<String>()
            .where((s) => s.trim().isNotEmpty)
            .join(', ');
        _mode = l['phoneType'] == 'mobile' && _listingPhone(l).isNotEmpty ? 'mobile' : 'fixed';
        final types = (l['types'] as List?)?.join(' ').toLowerCase() ?? '';
        if (types.contains('barb') || types.contains('homme')) _type = 'homme';
        final h = l['hours'];
        if (h is Map) {
          for (var i = 0; i < 7; i++) {
            final v = (h['$i'] ?? '').toString();
            final ranges = v.split(';').where((r) => r.contains('-')).toList();
            if (ranges.isEmpty) continue;
            final first = ranges.first.split('-');
            final last = ranges.last.split('-');
            var start = first[0].trim();
            var end = last[1].trim();
            if (start == '00:00' && (end == '24:00' || end == '23:59')) {
              start = '09:00';
              end = '20:00';
            }
            _days[i] = _Day(true, start, end == '24:00' ? '23:59' : end);
          }
        }
        for (final p in (l['prestations'] as List? ?? const [])) {
          if (p is! Map) continue;
          final name = (p['nom'] ?? '').toString().trim();
          if (name.isEmpty) continue;
          final price = (p['prixMin'] as num?)?.toDouble();
          final cat = (p['categorie'] ?? '').toString().trim();
          _svcs.add(_Svc(
            name: name,
            category: cat.isEmpty ? 'Beauté' : cat[0].toUpperCase() + cat.substring(1),
            price: price,
            duration: (p['dureeMin'] as num?)?.toInt(),
            selected: price != null,
          ));
        }
      }
      if (mounted) setState(() { _listing = l; _loading = false; });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  static String _listingPhone(Map<String, dynamic> l) =>
      ((l['whatsapp'] ?? l['phone'] ?? '') as String).trim();

  String _pretty(String e164) => claimPrettyPhone(e164);

  Future<void> _notMine() async {
    await ClaimIntent.clear();
    ref.invalidate(claimIntentProvider);
    if (!mounted) return;
    final nav = Navigator.of(context);
    if (widget.fromSignupCheck) {
      nav.pop(); // back to « Détails du salon »
    } else if (nav.canPop()) {
      // Pushed from the registration screen: continue with the classic signup.
      nav.pushReplacement(MaterialPageRoute(builder: (_) => const OwnerOnboardingStep1Screen()));
    }
    // Root route (web link): main.dart re-routes on the provider invalidation.
  }

  // ── WhatsApp ──────────────────────────────────────────────────────────

  Future<void> _openSupportOldNumber() async {
    final l = _listing ?? const {};
    final msg = _t(context, 'cl_old_number_message',
            'Bonjour, je revendique la fiche {salon} ({city}) sur Mon Salon, mais le numéro affiché ({phone}) n\'est plus le mien.')
        .replaceAll('{salon}', (l['name'] ?? '') as String)
        .replaceAll('{city}', (l['city'] ?? '') as String)
        .replaceAll('{phone}', _pretty(_listingPhone(l)));
    await launchUrl(
      Uri.parse('https://wa.me/$kMonSalonWhatsapp?text=${Uri.encodeComponent(msg)}'),
      mode: LaunchMode.externalApplication,
    );
    if (mounted) setState(() => _mode = 'oldNumber');
  }

  Future<void> _verifyAndClaim() async {
    final wa = _mode == 'mobile' ? _listingPhone(_listing!) : _typedWa;
    if (wa == null || wa.isEmpty) {
      showToast(context, _t(context, 'onboarding_whatsapp_required', 'Le numéro WhatsApp est obligatoire'));
      return;
    }
    setState(() => _busy = true);
    try {
      var available = true;
      try {
        final res = await FirebaseFunctions.instance
            .httpsCallable('checkWhatsappAvailable')
            .call({'whatsapp': wa, 'userType': 'owner'});
        available = (res.data is Map) && res.data['available'] == true;
      } catch (_) {}
      if (!mounted) return;
      final result = available
          ? await WhatsappOtpDialog.show(context, wa)
          : await WhatsappOtpDialog.showForClaim(context, wa);
      if (result == null || !mounted) return;
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid != null && available) {
        await FirebaseFirestore.instance.doc('users/$uid').update(
            {'whatsapp': wa, 'whatsappVerified': true}).catchError((_) {});
      }
      final res = await FirebaseFunctions.instance
          .httpsCallable('claimListing')
          .call({'placeId': widget.placeId, 'reason': _mode});
      _claimStatus = (res.data is Map ? res.data['status'] : null) as String? ?? 'pending';
      _provenWa = wa;
      if (mounted) setState(() => _step = 2);
    } on FirebaseFunctionsException catch (e) {
      if (mounted) showToast(context, e.message ?? _t(context, 'common_error_short', 'Erreur'));
    } catch (e) {
      if (mounted) showToast(context, '${_t(context, 'common_error_short', 'Erreur')} : $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── Création des données du salon puis écrans existants ─────────────

  Future<void> _continueToPhotos() async {
    final selected = _svcs.where((s) => s.selected).toList();
    if (selected.isEmpty) {
      showToast(context, _t(context, 'onb_services_required', 'Veuillez ajouter au moins un service'));
      return;
    }
    final l = _listing ?? const {};
    final uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    final hours = <String, dynamic>{
      for (var i = 0; i < 7; i++)
        _dayKeys[i]: _days[i].open
            ? {'isOpen': true, 'open': _days[i].start, 'close': _days[i].end}
            : {'isOpen': false},
    };
    final salonData = <String, dynamic>{
      'ownerId': uid,
      'name': _name.text.trim(),
      'address': _address.text.trim(),
      'description': '',
      'city': (l['city'] ?? '') as String,
      'country': 'Maroc',
      'category': 'Beauté',
      'currency': 'MAD',
      'salonType': _type,
      'timezone': 'Africa/Casablanca',
      'latitude': (l['lat'] as num?)?.toDouble(),
      'longitude': (l['lng'] as num?)?.toDouble(),
      'workingHours': hours,
      'services': [
        for (final s in selected)
          {
            'name': s.name,
            'category': s.category,
            'description': '',
            'price': s.price ?? 0,
            'duration': s.duration ?? 60,
            'isComplex': false,
          }
      ],
      'socialLinks': {'whatsapp': _provenWa ?? '', 'instagram': '', 'facebook': '', 'tiktok': ''},
      'plan': PlanConfig.planFree,
      'claimedListingId': widget.placeId,
      'claimStatus': _claimStatus,
      'claimReason': _mode,
      'claimListingPhone': _listingPhone(l),
    };
    await OnboardingProgress.save(step: 3, stepName: 'photos', data: salonData);
    if (!mounted) return;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => OwnerOnboardingStep2Screen(salonData: salonData),
    ));
  }

  // ── UI ─────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    Widget body;
    if (_loading) {
      body = const Center(child: CircularProgressIndicator(color: AppColors.green));
    } else if (_listing == null) {
      body = _message(_t(context, 'cl_not_found', 'Fiche introuvable'),
          _t(context, 'cl_not_found_body', 'Cette fiche n\'existe plus. Vous pouvez créer votre salon normalement.'));
    } else if (_listing!['claimedSalonId'] != null &&
        _listing!['claimedSalonId'] != FirebaseAuth.instance.currentUser?.uid) {
      body = _message(_t(context, 'cl_already', 'Fiche déjà revendiquée'),
          _t(context, 'cl_already_body', 'Cette fiche est déjà rattachée à un salon. Si c\'est une erreur, écrivez-nous sur WhatsApp.'));
    } else {
      body = switch (_step) {
        0 => _welcome(),
        1 => _whatsapp(),
        _ => _review(),
      };
    }
    return PopScope(
      canPop: _step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _step > 0 && !_busy) setState(() => _step--);
      },
      child: Scaffold(
        backgroundColor: AppColors.cream,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: body,
            ),
          ),
        ),
      ),
    );
  }

  Widget _message(String title, String text) => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Text(title, textAlign: TextAlign.center, style: AppText.title(24)),
          const SizedBox(height: 10),
          Text(text, textAlign: TextAlign.center, style: AppText.muted(14.5)),
          const SizedBox(height: 22),
          PrimaryButton(_t(context, 'cl_create_normal', 'Créer mon salon'), onTap: _notMine),
        ]),
      );

  Widget _topBar(String stepLabel) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 20, 0),
        child: Row(children: [
          IconButton(
            onPressed: _busy ? null : () => setState(() => _step--),
            icon: const Icon(Icons.chevron_left_rounded, size: 30, color: AppColors.greenDeep),
          ),
          const Spacer(),
          Text(stepLabel, style: AppText.body(13, w: FontWeight.w700, c: AppColors.textMuted)),
        ]),
      );

  Widget _listingCard() {
    final l = _listing!;
    final rating = (l['googleRating'] as num?)?.toDouble();
    final count = (l['googleReviewCount'] as num?)?.toInt() ?? 0;
    return AppCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text((l['name'] ?? '') as String, style: AppText.title(21)),
        const SizedBox(height: 4),
        Text([l['address'], l['city']].whereType<String>().where((s) => s.isNotEmpty).join(', '),
            style: AppText.muted(13.5)),
        if (rating != null) ...[
          const SizedBox(height: 8),
          Row(children: [
            const Icon(Icons.star_rounded, size: 18, color: AppColors.gold500),
            const SizedBox(width: 4),
            Text('${rating.toStringAsFixed(1).replaceAll('.', ',')} · $count ${_t(context, 'cl_reviews', 'avis')}',
                style: AppText.body(13.5, w: FontWeight.w700)),
            const SizedBox(width: 8),
            Text('Google', style: AppText.muted(12.5)),
          ]),
        ],
      ]),
    );
  }

  Widget _welcome() {
    final clicks = _listing!['contactClicks'];
    final month = DateTime.now().toIso8601String().substring(0, 7);
    final thisMonth = clicks is Map ? ((clicks[month] as num?)?.toInt() ?? 0) : 0;
    final total = clicks is Map ? ((clicks['total'] as num?)?.toInt() ?? 0) : 0;
    return ListView(padding: const EdgeInsets.fromLTRB(22, 24, 22, 28), children: [
      Text('Mon Salon Pro', style: AppText.label()),
      const SizedBox(height: 10),
      Text(_t(context, 'cl_welcome_title', 'Votre salon est déjà sur Mon Salon'), style: AppText.title(29)),
      const SizedBox(height: 18),
      _listingCard(),
      if (total > 0) ...[
        const SizedBox(height: 12),
        HeroCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('$thisMonth', style: AppText.display(40, c: Colors.white)),
            const SizedBox(height: 4),
            Text(_t(context, 'cl_contacts_month', 'clientes vous ont contacté via Mon Salon ce mois-ci'),
                style: AppText.body(14.5, w: FontWeight.w600, c: Colors.white)),
            const SizedBox(height: 4),
            Text(_t(context, 'cl_contacts_total', '{n} depuis le début').replaceAll('{n}', '$total'),
                style: AppText.body(13, c: AppColors.greenMint)),
          ]),
        ),
      ],
      const SizedBox(height: 16),
      Text(_t(context, 'cl_welcome_body', 'Recevez-les directement en réservation en ligne. C\'est gratuit.'),
          style: AppText.body(15, h: 1.5)),
      const SizedBox(height: 22),
      PrimaryButton(_t(context, 'cl_its_mine', 'C\'est bien mon salon'), onTap: () => setState(() => _step = 1)),
      const SizedBox(height: 6),
      Center(child: LinkText(_t(context, 'cl_not_mine', 'Ce n\'est pas mon salon'), color: AppColors.textMuted, onTap: _notMine)),
    ]);
  }

  Widget _whatsapp() {
    final phone = _pretty(_listingPhone(_listing!));
    final children = <Widget>[];
    if (_mode == 'mobile') {
      children.addAll([
        Text(_t(context, 'cl_wa_title_mobile', 'Vérifions votre numéro WhatsApp'), style: AppText.title(26)),
        const SizedBox(height: 12),
        Text.rich(TextSpan(style: AppText.body(15, h: 1.5), children: [
          TextSpan(text: '${_t(context, 'cl_wa_mobile_body', 'Nous allons envoyer un code WhatsApp au')} '),
          TextSpan(text: '\u2066$phone\u2069', style: AppText.body(15, w: FontWeight.w800)),
          TextSpan(text: ' ${_t(context, 'cl_wa_mobile_body2', '(le numéro de votre fiche).')}'),
        ])),
        const SizedBox(height: 8),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: LinkText(_t(context, 'cl_not_my_number', 'Ce n\'est plus mon numéro'), onTap: _openSupportOldNumber),
        ),
      ]);
    } else {
      final fixed = _mode == 'fixed';
      children.addAll([
        Text(
            fixed
                ? _t(context, 'cl_wa_title_fixed', 'Ajoutez le numéro WhatsApp du salon')
                : _t(context, 'cl_wa_title_old', 'Ajoutez votre numéro WhatsApp actuel'),
            style: AppText.title(26)),
        const SizedBox(height: 12),
        Text(
            fixed
                ? _t(context, 'cl_wa_fixed_body', 'Votre fiche indique un numéro fixe :')
                : _t(context, 'cl_wa_old_body', 'Ancien numéro de votre fiche :'),
            style: AppText.muted(14.5)),
        Directionality(
          textDirection: TextDirection.ltr,
          child: Text(phone, style: AppText.body(16, w: FontWeight.w800)),
        ),
        const SizedBox(height: 18),
        FieldLabel(_t(context, 'cl_wa_field', 'Numéro WhatsApp')),
        CountryPhoneField(onChanged: (v) => _typedWa = v),
        const SizedBox(height: 8),
        Text(_t(context, 'cl_wa_we_send', 'Nous y envoyons un code par WhatsApp.'), style: AppText.muted(13.5)),
        const SizedBox(height: 10),
        InfoBox(
          text: fixed
              ? _t(context, 'cl_wa_team_call', 'Notre équipe vous appellera au {phone} pour confirmer que vous êtes bien le propriétaire.')
                  .replaceAll('{phone}', phone)
              : _t(context, 'cl_wa_team_contact', 'Notre équipe vous contacte pour confirmer que vous êtes bien le propriétaire.'),
        ),
      ]);
    }
    return Column(children: [
      _topBar('1/4'),
      Expanded(
        child: ListView(padding: const EdgeInsets.fromLTRB(22, 8, 22, 24), children: children),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(22, 0, 22, 20),
        child: _busy
            ? const SizedBox(height: 54, child: Center(child: CircularProgressIndicator(color: AppColors.green)))
            : PrimaryButton(_t(context, 'cl_wa_send', 'Recevoir le code'), onTap: _verifyAndClaim),
      ),
    ]);
  }

  // ── Vérifiez vos informations (checklist) ───────────────────────────

  String _dayLabel(int i) => _t(context, 'cl_day_$i', ['Lun', 'Mar', 'Mer', 'Jeu', 'Ven', 'Sam', 'Dim'][i]);

  Widget _block(String key, String label, List<Widget> lines, VoidCallback onEdit) {
    final ok = _ok.contains(key);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: ok ? AppColors.green : AppColors.border, width: ok ? 1.5 : 1),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        InkWell(
          customBorder: const CircleBorder(),
          onTap: () => setState(() => ok ? _ok.remove(key) : _ok.add(key)),
          child: Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: ok ? AppColors.green : Colors.white,
              shape: BoxShape.circle,
              border: Border.all(color: ok ? AppColors.green : AppColors.textDisabled, width: 1.5),
            ),
            child: ok ? const Icon(Icons.check_rounded, size: 18, color: Colors.white) : null,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label.toUpperCase(), style: AppText.label()),
            const SizedBox(height: 4),
            ...lines,
          ]),
        ),
        TextButton(onPressed: onEdit, child: Text(_t(context, 'cl_edit', 'Modifier'), style: AppText.body(13.5, w: FontWeight.w700, c: AppColors.green))),
      ]),
    );
  }

  String _typeLabel(String t) => switch (t) {
        'homme' => _t(context, 'cl_type_homme', 'Salon homme'),
        'mixte' => _t(context, 'cl_type_mixte', 'Salon mixte'),
        _ => _t(context, 'cl_type_femme', 'Salon femme'),
      };

  Widget _review() {
    final total = 4;
    final done = _ok.length;
    final cur = 'MAD';
    final svcLines = <Widget>[
      if (_svcs.isEmpty) ...[
        Text(_t(context, 'cl_svc_empty', 'Ajoutez vos prestations'), style: AppText.body(14.5, w: FontWeight.w700)),
        Text(_t(context, 'cl_svc_empty_sub', 'Nous n\'en avons pas trouvé sur votre site.'), style: AppText.muted(13)),
      ],
      for (final s in _svcs)
        InkWell(
          onTap: () {
            if (!s.selected && s.price == null) {
              _editService(s);
            } else {
              setState(() => s.selected = !s.selected);
            }
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(children: [
              Icon(s.selected ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                  size: 20, color: s.selected ? AppColors.green : AppColors.textDisabled),
              const SizedBox(width: 8),
              Expanded(child: Text(s.name, style: AppText.body(14))),
              Text(s.price == null ? '—' : '${s.price!.toStringAsFixed(0)} $cur', style: AppText.body(13.5, w: FontWeight.w700)),
            ]),
          ),
        ),
      const SizedBox(height: 4),
      LinkText(_t(context, 'cl_svc_add', '+ Ajouter une prestation'), onTap: () => _editService(null)),
    ];

    return Column(children: [
      _topBar('2/4'),
      Expanded(
        child: ListView(padding: const EdgeInsets.fromLTRB(22, 4, 22, 20), children: [
          Text(_t(context, 'cl_review_title', 'Vérifiez vos informations'), style: AppText.title(26)),
          const SizedBox(height: 10),
          Row(children: [
            Pill('$done/$total', bg: AppColors.greenSoft, fg: AppColors.greenOk, height: 26),
            const Spacer(),
            SoftButton('✓ ${_t(context, 'cl_validate_all', 'Tout valider')}',
                expand: false, height: 40,
                onTap: () => setState(() => _ok.addAll(['name', 'address', 'hours', 'services']))),
          ]),
          const SizedBox(height: 14),
          _block('name', _t(context, 'cl_b_name', 'Nom du salon'), [
            Text(_name.text, style: AppText.body(15, w: FontWeight.w700)),
            Text(_typeLabel(_type), style: AppText.muted(13)),
          ], _editName),
          _block('address', _t(context, 'cl_b_address', 'Adresse'), [
            Text(_address.text, style: AppText.body(14)),
            Text((_listing!['city'] ?? '') as String, style: AppText.muted(13)),
          ], _editAddress),
          _block('hours', _t(context, 'cl_b_hours', 'Horaires'), [
            for (var i = 0; i < 7; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 1),
                child: Row(children: [
                  SizedBox(width: 44, child: Text(_dayLabel(i), style: AppText.muted(13))),
                  Text(
                    _days[i].open ? '\u2066${_days[i].start} – ${_days[i].end}\u2069' : _t(context, 'cl_closed', 'Fermé'),
                    style: AppText.body(13.5, w: FontWeight.w600),
                  ),
                ]),
              ),
          ], _editHours),
          _block('services', _t(context, 'cl_b_services', 'Prestations'), svcLines, () => _editService(null)),
          const SizedBox(height: 6),
          Text(_t(context, 'cl_source', 'Informations reprises de votre fiche Google et de votre site'),
              textAlign: TextAlign.center, style: AppText.muted(12.5)),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(22, 0, 22, 20),
        child: PrimaryButton(
          _t(context, 'cl_continue', 'Continuer'),
          color: done == total ? AppColors.green : AppColors.textDisabled,
          onTap: done == total
              ? _continueToPhotos
              : () => showToast(context, _t(context, 'cl_validate_first', 'Validez chaque bloc (ou « Tout valider »).')),
        ),
      ),
    ]);
  }

  Future<void> _editName() async {
    final ctrl = TextEditingController(text: _name.text);
    var type = _type;
    const types = ['femme', 'homme', 'mixte'];
    await showContentSheet<void>(context,
        title: _t(context, 'cl_b_name', 'Nom du salon'),
        child: StatefulBuilder(
          builder: (c, set) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            AppField(controller: ctrl),
            const SizedBox(height: 12),
            Segmented(
              items: [for (final t in types) _typeLabel(t)],
              selected: types.indexOf(type),
              onSelect: (i) => set(() => type = types[i]),
            ),
            const SizedBox(height: 16),
            PrimaryButton(_t(context, 'cl_save', 'Enregistrer'), height: 50, onTap: () {
              if (ctrl.text.trim().isEmpty) return;
              setState(() {
                _name.text = ctrl.text.trim();
                _type = type;
                _ok.add('name');
              });
              Navigator.pop(c);
            }),
          ]),
        ));
  }

  Future<void> _editAddress() async {
    final ctrl = TextEditingController(text: _address.text);
    await showContentSheet<void>(context,
        title: _t(context, 'cl_b_address', 'Adresse'),
        child: Builder(
          builder: (c) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            AppField(controller: ctrl, maxLines: 2),
            const SizedBox(height: 16),
            PrimaryButton(_t(context, 'cl_save', 'Enregistrer'), height: 50, onTap: () {
              setState(() {
                _address.text = ctrl.text.trim();
                _ok.add('address');
              });
              Navigator.pop(c);
            }),
          ]),
        ));
  }

  Future<void> _editHours() async {
    final copy = [for (final d in _days) _Day(d.open, d.start, d.end)];
    final re = RegExp(r'^([01]\d|2[0-3]):[0-5]\d$');
    await showContentSheet<void>(context,
        title: _t(context, 'cl_b_hours', 'Horaires'),
        child: StatefulBuilder(
          builder: (c, set) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var i = 0; i < 7; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(children: [
                  SizedBox(width: 46, child: Text(_dayLabel(i), style: AppText.body(14, w: FontWeight.w600))),
                  Switch(value: copy[i].open, activeThumbColor: AppColors.green, onChanged: (v) => set(() => copy[i].open = v)),
                  const SizedBox(width: 6),
                  if (copy[i].open) ...[
                    Expanded(child: _timeField(copy[i].start, (v) => copy[i].start = v)),
                    const Padding(padding: EdgeInsets.symmetric(horizontal: 6), child: Text('–')),
                    Expanded(child: _timeField(copy[i].end, (v) => copy[i].end = v)),
                  ] else
                    Expanded(child: Text(_t(context, 'cl_closed', 'Fermé'), style: AppText.muted(14))),
                ]),
              ),
            const SizedBox(height: 14),
            PrimaryButton(_t(context, 'cl_save', 'Enregistrer'), height: 50, onTap: () {
              final bad = copy.any((d) => d.open && (!re.hasMatch(d.start) || !re.hasMatch(d.end) || d.start.compareTo(d.end) >= 0));
              if (bad) {
                showToast(c, _t(context, 'cl_hours_invalid', 'Horaires invalides (format 09:00).'));
                return;
              }
              setState(() {
                for (var i = 0; i < 7; i++) {
                  _days[i] = copy[i];
                }
                _ok.add('hours');
              });
              Navigator.pop(c);
            }),
          ]),
        ));
  }

  Widget _timeField(String initial, ValueChanged<String> onChanged) => SizedBox(
        height: 44,
        child: TextFormField(
 inputFormatters: [LengthLimitingTextInputFormatter(2000)],
          initialValue: initial,
          textAlign: TextAlign.center,
          keyboardType: TextInputType.datetime,
          onChanged: (v) => onChanged(v.trim()),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: Colors.white,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppColors.border)),
          ),
        ),
      );

  Future<void> _editService(_Svc? svc) async {
    final name = TextEditingController(text: svc?.name ?? '');
    final price = TextEditingController(text: svc?.price?.toStringAsFixed(0) ?? '');
    final dur = TextEditingController(text: '${svc?.duration ?? 60}');
    await showContentSheet<void>(context,
        title: svc == null ? _t(context, 'cl_svc_add', '+ Ajouter une prestation') : svc.name,
        child: Builder(
          builder: (c) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            AppField(label: _t(context, 'cl_svc_name', 'Nom'), controller: name),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: AppField(label: _t(context, 'cl_svc_price', 'Prix (MAD)'), controller: price, keyboard: TextInputType.number)),
              const SizedBox(width: 10),
              Expanded(child: AppField(label: _t(context, 'cl_svc_duration', 'Durée (min)'), controller: dur, keyboard: TextInputType.number)),
            ]),
            const SizedBox(height: 16),
            PrimaryButton(_t(context, 'cl_save', 'Enregistrer'), height: 50, onTap: () {
              final p = double.tryParse(price.text.replaceAll(',', '.').trim());
              final d = int.tryParse(dur.text.trim());
              if (name.text.trim().isEmpty || p == null || d == null || d <= 0) {
                showToast(c, _t(context, 'cl_svc_invalid', 'Nom, prix et durée sont requis.'));
                return;
              }
              setState(() {
                if (svc == null) {
                  _svcs.add(_Svc(name: name.text.trim(), category: 'Beauté', price: p, duration: d, selected: true));
                } else {
                  svc
                    ..name = name.text.trim()
                    ..price = p
                    ..duration = d
                    ..selected = true;
                }
              });
              Navigator.pop(c);
            }),
          ]),
        ));
  }
}

// ───────────────────────────────────────────────────────────────────────
// Fin du parcours (cas A validé / cas B-C en attente)
// ───────────────────────────────────────────────────────────────────────

class ClaimDoneScreen extends StatelessWidget {
  const ClaimDoneScreen({super.key, required this.salonData});
  final Map<String, dynamic> salonData;

  @override
  Widget build(BuildContext context) {
    final approved = salonData['claimStatus'] == 'approved';
    final fixed = salonData['claimReason'] == 'fixed';
    final phone = claimPrettyPhone((salonData['claimListingPhone'] ?? '') as String);
    final images = (salonData['images'] as List?)?.whereType<String>().toList() ?? const [];
    void openApp() => Navigator.of(context).popUntil((r) => r.isFirst);

    final preview = AppCard(
      padding: EdgeInsets.zero,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (images.isNotEmpty)
          ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(AppRadius.card)),
            child: Image.network(images.first, height: 150, fit: BoxFit.cover),
          ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text((salonData['name'] ?? '') as String, style: AppText.title(20)),
            const SizedBox(height: 4),
            Text([salonData['address'], salonData['city']].whereType<String>().where((s) => s.isNotEmpty).join(', '),
                style: AppText.muted(13)),
          ]),
        ),
      ]),
    );

    final children = <Widget>[
      const SizedBox(height: 12),
      Center(
        child: Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(color: approved ? AppColors.greenLight : AppColors.amberBg, shape: BoxShape.circle),
          child: Icon(approved ? Icons.check_rounded : Icons.more_horiz_rounded,
              size: 34, color: approved ? AppColors.greenOk : AppColors.amberFg),
        ),
      ),
      const SizedBox(height: 16),
      Text(
        approved
            ? _t(context, 'cl_done_title', 'Votre salon est en ligne')
            : _t(context, 'cl_pending_title', 'Revendication en cours de vérification'),
        textAlign: TextAlign.center,
        style: AppText.title(26),
      ),
      const SizedBox(height: 16),
      if (approved) ...[
        preview,
        const SizedBox(height: 8),
        Text(_t(context, 'cl_done_preview', 'Aperçu de votre page sur monsalonmaroc.ma'),
            textAlign: TextAlign.center, style: AppText.muted(13)),
        const SizedBox(height: 18),
        PrimaryButton(_t(context, 'cl_done_see_page', 'Voir ma page'), onTap: () {
          final id = (salonData['ownerId'] ?? '') as String;
          launchUrl(Uri.parse('$kSiteOrigin/salon.html?id=$id'), mode: LaunchMode.externalApplication);
        }),
        const SizedBox(height: 8),
        SoftButton(_t(context, 'cl_open_app', 'Ouvrir l\'app'), onTap: openApp),
      ] else ...[
        Center(child: Pill(_t(context, 'cl_pending_chip', 'En attente de vérification'), bg: AppColors.amberBg, fg: AppColors.amberFg, height: 28)),
        const SizedBox(height: 12),
        Text(
          fixed
              ? _t(context, 'cl_pending_call', 'Nous vous appelons au {phone} sous 24-48 h.').replaceAll('{phone}', '\u2066$phone\u2069')
              : _t(context, 'cl_pending_contact', 'Notre équipe vous contacte.'),
          textAlign: TextAlign.center,
          style: AppText.body(15, h: 1.5),
        ),
        const SizedBox(height: 14),
        InfoBox(text: '✓ ${_t(context, 'cl_pending_use_app', 'Vous pouvez déjà utiliser l\'app : agenda, équipe, clientes.')}'),
        const SizedBox(height: 10),
        Text(_t(context, 'cl_pending_public', 'Votre page publique garde l\'ancienne fiche jusqu\'à la confirmation de notre équipe.'),
            textAlign: TextAlign.center, style: AppText.muted(13)),
        const SizedBox(height: 18),
        PrimaryButton(_t(context, 'cl_open_app', 'Ouvrir l\'app'), onTap: openApp),
      ],
      if (kIsWeb) ...[
        const SizedBox(height: 22),
        const InstallAppCard(),
      ],
    ];

    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: AppColors.cream,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: ListView(padding: const EdgeInsets.fromLTRB(22, 20, 22, 28), children: children),
            ),
          ),
        ),
      ),
    );
  }
}

/// Bandeau ambre de l'accueil pendant la vérification (cas fixe / ancien numéro).
class ClaimPendingBanner extends StatelessWidget {
  const ClaimPendingBanner({super.key, required this.claim});
  final Map<String, dynamic> claim;

  @override
  Widget build(BuildContext context) {
    final fixed = claim['reason'] == 'fixed';
    final phone = claimPrettyPhone((claim['listingPhone'] ?? '') as String);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.amberBg,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: const Color(0xFFF1DDB5)),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Icon(Icons.hourglass_top_rounded, color: AppColors.amberFg, size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: Text.rich(TextSpan(children: [
            TextSpan(
              text: _t(context, 'cl_pending_chip', 'En attente de vérification'),
              style: AppText.body(14, w: FontWeight.w700, c: AppColors.amberFg),
            ),
            TextSpan(
              text: ' · ${fixed ? _t(context, 'cl_pending_call', 'Nous vous appelons au {phone} sous 24-48 h.').replaceAll('{phone}', '\u2066$phone\u2069') : _t(context, 'cl_pending_contact', 'Notre équipe vous contacte.')}',
              style: AppText.body(13.5, c: AppColors.amberFg),
            ),
          ])),
        ),
      ]),
    );
  }
}

/// Web : « Installez l'app pour être prévenu de chaque réservation »
/// (fin d'inscription par le site — revendication ou « Ajouter mon salon »).
class InstallAppCard extends StatelessWidget {
  const InstallAppCard({super.key});

  static const _appStore = 'https://apps.apple.com/ma/app/mon-salon-pro/id6760326230';
  static const _playStore = 'https://play.google.com/store/apps/details?id=com.blagence.monsalonpro';

  @override
  Widget build(BuildContext context) => AppCard(
        child: Column(children: [
          Text(_t(context, 'cl_install_app', 'Installez l\'app pour être prévenu de chaque réservation'),
              textAlign: TextAlign.center, style: AppText.body(14.5, w: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(_t(context, 'cl_install_same_account', 'Même compte, mêmes données.'), style: AppText.muted(13)),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: SoftButton('App Store', icon: Icons.apple, onTap: () => launchUrl(Uri.parse(_appStore)))),
            const SizedBox(width: 10),
            Expanded(child: SoftButton('Google Play', icon: Icons.shop_rounded, onTap: () => launchUrl(Uri.parse(_playStore)))),
          ]),
        ]),
      );
}

/// +212612345678 -> "+212 6 12 34 56 78" (Moroccan numbers only).
String claimPrettyPhone(String e164) {
  final d = e164.replaceAll(RegExp(r'\D'), '');
  if (d.startsWith('212') && d.length == 12) {
    return '+212 ${d[3]} ${d.substring(4, 6)} ${d.substring(6, 8)} ${d.substring(8, 10)} ${d.substring(10)}';
  }
  return e164;
}
