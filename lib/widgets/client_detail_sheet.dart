import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/appointment_model.dart';
import '../models/client_summary_model.dart';
import '../models/salon_model.dart';
import '../models/team_member_model.dart';
import '../providers/owner_providers.dart';
import '../screens/owner_appointments_screen.dart';
import '../services/app_localizations.dart';
import '../services/database_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../utils/currency_helper.dart';
import '../utils/timezone_helper.dart';
import 'ds/ui.dart';

/// Show the full client-detail bottom sheet for [client]. Returns when
/// the user dismisses the sheet.
Future<void> showClientDetailSheet(
  BuildContext context, {
  required ClientSummaryModel client,
  required SalonModel salon,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.92,
      ),
      child: ClientDetailSheet(client: client, salon: salon),
    ),
  );
}

/// In-memory cache of the async fetches needed by the detail sheet
/// (loyalty balance, upcoming RDV list, past RDV list, blacklist
/// status, no-show reputation). Re-opening the same client within
/// `_ttl` returns instantly with no Firestore reads. Re-opening after
/// expiry, or hitting Edit notes / VIP toggle, refreshes the entry.
///
/// Lives at module scope so it survives sheet dismissal but resets on
/// app restart — adequate for a per-session optimisation.
class _ClientDetailCache {
  static const Duration _ttl = Duration(minutes: 5);
  static final Map<String, _CacheEntry> _store = {};

  static _ClientDetailData? get(String key) {
    final e = _store[key];
    if (e == null) return null;
    if (DateTime.now().difference(e.cachedAt) > _ttl) {
      _store.remove(key);
      return null;
    }
    return e.data;
  }

  static void put(String key, _ClientDetailData data) {
    _store[key] = _CacheEntry(data, DateTime.now());
  }

  static void invalidate(String key) => _store.remove(key);

  /// Returns the cache key used for a given (salonId, client) pair.
  static String makeKey(String salonId, ClientSummaryModel c) =>
      '$salonId|${c.id}';
}

class _CacheEntry {
  _CacheEntry(this.data, this.cachedAt);
  final _ClientDetailData data;
  final DateTime cachedAt;
}

/// Aggregated payload returned by a single load() call. All fields
/// are nullable / default-safe so a partial fetch failure (e.g. one
/// of the queries timing out) still renders most of the sheet.
class _ClientDetailData {
  _ClientDetailData({
    required this.loyaltyBalance,
    required this.upcoming,
    required this.past,
    required this.isBlocked,
    required this.reputationCancelRate,
    required this.reputationTotal,
    required this.isVip,
    required this.ownerNotes,
  });
  final double loyaltyBalance;
  final List<AppointmentModel> upcoming;
  final List<AppointmentModel> past;
  final bool isBlocked;
  final int? reputationCancelRate; // 0-100, null if no global rep doc
  final int? reputationTotal; // total lifetime bookings cross-salon
  final bool isVip;
  final String? ownerNotes;
}

/// Tier thresholds based on visitCount. Returns the tier name + emoji
/// + color. Picked low thresholds so even modest-traffic salons see
/// tiers move — owners want recognition of recurring clients fast.
class _LoyaltyTier {
  const _LoyaltyTier(this.key, this.emoji, this.bg, this.fg);
  final String key; // 'starter' | 'silver' | 'gold' | 'vip'
  final String emoji;
  final Color bg;
  final Color fg;

  static _LoyaltyTier of(int visitCount) {
    if (visitCount >= 25) return const _LoyaltyTier('vip', '👑', AppColors.goldBg, AppColors.goldFg);
    if (visitCount >= 10) return const _LoyaltyTier('gold', '🥇', AppColors.goldBg, AppColors.goldFg);
    if (visitCount >= 3) return const _LoyaltyTier('silver', '🥈', AppColors.beigeDark, AppColors.greenDeep);
    return const _LoyaltyTier('starter', '🌱', AppColors.greenLight, AppColors.greenOk);
  }

  String label(AppLocalizations? l) {
    switch (key) {
      case 'vip': return l?.tr('client_tier_vip') ?? 'VIP';
      case 'gold': return l?.tr('client_tier_gold') ?? 'Gold';
      case 'silver': return l?.tr('client_tier_silver') ?? 'Silver';
      default: return l?.tr('client_tier_starter') ?? 'Nouveau';
    }
  }
}

/// Client detail content. Used in two places:
/// - phone: inside the modal bottom sheet ([showClientDetailSheet]);
/// - tablet: [embedded] = true, rendered in the right-hand panel of the
///   clients master-detail (the parent provides card + scroll, and no
///   route is popped on block / book — [onBlocked] is called instead).
class ClientDetailSheet extends ConsumerStatefulWidget {
  const ClientDetailSheet({
    super.key,
    required this.client,
    required this.salon,
    this.embedded = false,
    this.onBlocked,
  });
  final ClientSummaryModel client;
  final SalonModel salon;
  final bool embedded;
  final VoidCallback? onBlocked;

  @override
  ConsumerState<ClientDetailSheet> createState() => _ClientDetailSheetState();
}

class _ClientDetailSheetState extends ConsumerState<ClientDetailSheet> {
  late final String _cacheKey;
  _ClientDetailData? _data;
  bool _loading = false;
  String? _error;
  bool _showAllUpcoming = false;
  bool _showAllPast = false;
  bool _vipToggling = false;
  bool _notesEditing = false;
  final _notesCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _cacheKey = _ClientDetailCache.makeKey(widget.salon.id, widget.client);
    final cached = _ClientDetailCache.get(_cacheKey);
    if (cached != null) {
      _data = cached;
      _notesCtrl.text = cached.ownerNotes ?? '';
    } else {
      _refresh();
    }
  }

  @override
  void dispose() {
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _refresh({bool bypassCache = false}) async {
    if (bypassCache) _ClientDetailCache.invalidate(_cacheKey);
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final db = DatabaseService();
      final fs = FirebaseFirestore.instance;
      final salonId = widget.salon.id;
      final client = widget.client;
      // Compare upcoming/past appointments against the SALON's wall
      // clock, not the device's — `appointment.dateTime` is stored as
      // wall-clock-UTC of the salon TZ (see
      // reference_wall_clock_utc_convention.md), and `DateTime.now()`
      // would drift by the salon's offset on a non-salon-TZ device.
      final now = TimezoneHelper.salonWallClockNow(widget.salon.timezone);
      // Reputation key — `clientReputation/{userId}` for registered,
      // `walkin_{digits}` mirror for walk-ins (CF maintains both).
      final repDocId = client.isWalkIn
          ? client.id // already 'walkin_<digits>'
          : client.clientId;

      // Past / upcoming queries are routed differently depending on
      // whether we have a Firebase UID or only a phone number:
      //
      // • Registered client → query by clientId. Uses existing
      //   composite indexes:
      //     #1 appointments(clientId, status, dateTime ASC)
      //     #2 appointments(clientId, status, dateTime DESC)
      //   salonId is filtered client-side (small result set, ≤ 30 docs).
      //
      // • Walk-in client → query by clientPhone since appointment.clientId
      //   for walk-ins is the literal string 'walk-in'. Uses existing:
      //     #6 appointments(salonId, clientPhone, dateTime ASC)
      //
      // The previous version queried salonId+clientId+dateTime which had
      // no matching index — catchError swallowed the error and the
      // history rendered empty even for clients with 80+ visits.
      Future<List<AppointmentModel>> fetchPast;
      Future<List<AppointmentModel>> fetchUpcoming;

      if (client.isWalkIn) {
        final phoneE164 = _normalisePhoneToE164(client.clientPhone);
        if (phoneE164.isEmpty) {
          fetchPast = Future.value([]);
          fetchUpcoming = Future.value([]);
        } else {
          // The phone only lives in private/contact since the PII split,
          // so walk-in history is resolved server-side (one call feeds both
          // lists). Times come back as wall-clock-UTC millis.
          final all = FirebaseFunctions.instance
              .httpsCallable('ownerGetWalkInHistory')
              .call({'salonId': salonId, 'clientPhone': phoneE164})
              .then((res) {
            final rows = (res.data['appointments'] as List?) ?? const [];
            return rows.map((r) {
              final m = Map<String, dynamic>.from(r as Map);
              return AppointmentModel(
                id: m['id'] as String,
                clientId: 'walk-in',
                salonId: salonId,
                salonName: widget.salon.name,
                serviceName: m['serviceName'] as String? ?? '',
                price: (m['price'] as num?)?.toDouble() ?? 0,
                dateTime: DateTime.fromMillisecondsSinceEpoch(
                    (m['dateTimeMs'] as num?)?.toInt() ?? 0,
                    isUtc: true),
                status: m['status'] as String? ?? '',
                createdAt: DateTime.now(),
                durationMinutes: (m['durationMinutes'] as num?)?.toInt() ?? 30,
                clientName: client.clientName,
                clientPhone: client.clientPhone,
                assignedMemberId: m['assignedMemberId'] as String?,
                assignedMemberName: m['assignedMemberName'] as String?,
              );
            }).toList();
          });
          fetchPast = all.then((list) => list
              .where((a) => !a.dateTime.isAfter(now))
              .take(10)
              .toList());
          fetchUpcoming = all.then((list) => list
              .where((a) => a.dateTime.isAfter(now) && a.status == 'upcoming')
              .toList()
            ..sort((a, b) => a.dateTime.compareTo(b.dateTime)));
        }
      } else {
        final uid = client.clientId;
        if (uid.isEmpty) {
          fetchPast = Future.value([]);
          fetchUpcoming = Future.value([]);
        } else {
          // Scoped to this salon server-side (index salonId + clientId +
          // dateTime). The previous cross-salon limit(10) + client-side
          // salonId filter lost this salon's history as soon as the client
          // also booked elsewhere.
          final base = fs
              .collection('appointments')
              .where('salonId', isEqualTo: salonId)
              .where('clientId', isEqualTo: uid);
          fetchPast = base
              .where('dateTime', isLessThanOrEqualTo: Timestamp.fromDate(now))
              .orderBy('dateTime', descending: true)
              .limit(10)
              .get()
              .then((q) => q.docs.map((d) => AppointmentModel.fromFirestore(d)).toList());
          fetchUpcoming = base
              .where('dateTime', isGreaterThan: Timestamp.fromDate(now))
              .orderBy('dateTime')
              .limit(30)
              .get()
              .then((s) => s.docs
                  .map((d) => AppointmentModel.fromFirestore(d))
                  .where((a) => a.status == 'upcoming')
                  .take(20)
                  .toList());
        }
      }

      // Run independent reads in parallel.
      final results = await Future.wait<dynamic>([
        // Loyalty balance — registered users only (walk-ins have no UID
        // in our points system).
        if (!client.isWalkIn && client.clientId.isNotEmpty)
          db.getUserPointsForSalon(client.clientId, salonId)
        else
          Future.value(0.0),
        fetchUpcoming.catchError((e) {
          debugPrint('[ClientDetail] upcoming query failed: $e');
          return <AppointmentModel>[];
        }),
        fetchPast.catchError((e) {
          debugPrint('[ClientDetail] past query failed: $e');
          return <AppointmentModel>[];
        }),
        // Blacklist check — single doc read on the salon.
        db.isBlacklisted(
          salonId,
          phone: client.clientPhone.isNotEmpty ? client.clientPhone : null,
          userId: client.isWalkIn ? null : client.clientId,
        ),
        // Cross-salon no-show reputation. May not exist for fresh
        // clients — null-safe handle.
        if (repDocId.isNotEmpty)
          fs.collection('clientReputation').doc(repDocId).get().then(
                (d) => d.exists ? d.data() : null,
              ).catchError((_) => null)
        else
          Future.value(null),
        // Re-read the client summary to pick up isVip + ownerNotes —
        // these are written by Zayna or our new CFs and may have
        // changed since the parent screen loaded the list.
        fs
            .collection('salons')
            .doc(salonId)
            .collection('clientSummaries')
            .doc(client.id)
            .get()
            .then((d) => d.data())
            .catchError((_) => null),
      ]);

      final loyaltyBalance = (results[0] as num).toDouble();
      final upcoming = results[1] as List<AppointmentModel>;
      final past = results[2] as List<AppointmentModel>;
      final isBlocked = results[3] as bool;
      final rep = results[4] as Map<String, dynamic>?;
      final summary = results[5] as Map<String, dynamic>?;

      final data = _ClientDetailData(
        loyaltyBalance: loyaltyBalance,
        upcoming: upcoming,
        past: past,
        isBlocked: isBlocked,
        reputationCancelRate: (rep?['cancellationRate'] as num?)?.toInt(),
        reputationTotal: (rep?['totalPast'] as num?)?.toInt(),
        isVip: summary?['isVip'] == true,
        ownerNotes: summary?['ownerNotes'] as String?,
      );
      _ClientDetailCache.put(_cacheKey, data);
      if (mounted) {
        setState(() {
          _data = data;
          _notesCtrl.text = data.ownerNotes ?? '';
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  // ── Actions ───────────────────────────────────────────────────

  Future<void> _toggleVip() async {
    final d = _data;
    if (d == null) return;
    if (widget.client.clientPhone.isEmpty) {
      _toast(AppLocalizations.of(context)?.tr('client_detail_no_phone') ??
          'Numéro WhatsApp manquant pour ce client.');
      return;
    }
    setState(() => _vipToggling = true);
    try {
      await FirebaseFunctions.instance.httpsCallable('ownerSetClientVip').call({
        'salonId': widget.salon.id,
        'clientPhone': widget.client.clientPhone,
        'isVip': !d.isVip,
      });
      // Optimistic local update + cache invalidation so next open
      // re-fetches truth.
      _ClientDetailCache.invalidate(_cacheKey);
      if (mounted) {
        setState(() {
          _data = _ClientDetailData(
            loyaltyBalance: d.loyaltyBalance,
            upcoming: d.upcoming,
            past: d.past,
            isBlocked: d.isBlocked,
            reputationCancelRate: d.reputationCancelRate,
            reputationTotal: d.reputationTotal,
            isVip: !d.isVip,
            ownerNotes: d.ownerNotes,
          );
          _vipToggling = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _vipToggling = false);
        _toast((AppLocalizations.of(context)?.tr('client_detail_action_failed') ??
                'Action échouée : {error}')
            .replaceAll('{error}', e.toString()));
      }
    }
  }

  Future<void> _saveNotes() async {
    final d = _data;
    if (d == null) return;
    if (widget.client.clientPhone.isEmpty) {
      _toast(AppLocalizations.of(context)?.tr('client_detail_no_phone') ??
          'Numéro WhatsApp manquant pour ce client.');
      return;
    }
    final newNotes = _notesCtrl.text.trim();
    try {
      await FirebaseFunctions.instance.httpsCallable('ownerUpdateClientNotes').call({
        'salonId': widget.salon.id,
        'clientPhone': widget.client.clientPhone,
        'notes': newNotes,
      });
      _ClientDetailCache.invalidate(_cacheKey);
      if (mounted) {
        setState(() {
          _data = _ClientDetailData(
            loyaltyBalance: d.loyaltyBalance,
            upcoming: d.upcoming,
            past: d.past,
            isBlocked: d.isBlocked,
            reputationCancelRate: d.reputationCancelRate,
            reputationTotal: d.reputationTotal,
            isVip: d.isVip,
            ownerNotes: newNotes,
          );
          _notesEditing = false;
        });
        _toast(AppLocalizations.of(context)?.tr('client_detail_notes_saved') ??
            'Notes enregistrées.');
      }
    } catch (e) {
      if (mounted) {
        _toast((AppLocalizations.of(context)?.tr('client_detail_action_failed') ??
                'Action échouée : {error}')
            .replaceAll('{error}', e.toString()));
      }
    }
  }

  Future<void> _blockClient() async {
    final l = AppLocalizations.of(context);
    final c = widget.client;
    final confirm = await showConfirm(
      context,
      icon: Icons.block_rounded,
      title: l?.tr('clients_block_title') ?? 'Bloquer ce client ?',
      text: (l?.tr('clients_block_msg') ?? '{name} ne pourra plus réserver dans votre salon.')
          .replaceAll('{name}', c.clientName),
      confirm: l?.tr('clients_block') ?? 'Bloquer',
      cancel: l?.tr('common_cancel') ?? 'Annuler',
    );
    if (!confirm || !mounted) return;
    final entry = <String, dynamic>{
      'name': c.clientName,
      'blockedAt': Timestamp.now(),
    };
    if (c.clientPhone.isNotEmpty) entry['phone'] = c.clientPhone;
    if (!c.isWalkIn && c.clientId.isNotEmpty) entry['userId'] = c.clientId;
    await DatabaseService().addToBlacklist(widget.salon.id, entry);
    _ClientDetailCache.invalidate(_cacheKey);
    if (mounted) {
      _toast((l?.tr('clients_blocked_success') ?? '{name} a été bloqué')
          .replaceAll('{name}', c.clientName));
      if (widget.embedded) {
        // Tablet panel: no route to close — reload so the panel reflects
        // the blocked state, and let the parent react.
        _refresh(bypassCache: true);
        widget.onBlocked?.call();
      } else {
        Navigator.pop(context);
      }
    }
  }

  void _openWhatsApp() {
    final phone = widget.client.clientPhone;
    if (phone.isEmpty) {
      _toast(AppLocalizations.of(context)?.tr('client_detail_no_phone') ??
          'Numéro WhatsApp manquant pour ce client.');
      return;
    }
    final digits = phone.replaceAll(RegExp(r'\D'), '');
    launchUrl(Uri.parse('https://wa.me/$digits'),
        mode: LaunchMode.externalApplication);
  }

  void _openBookNow() {
    final team = ref.read(ownerTeamProvider).valueOrNull ?? <TeamMemberModel>[];
    final phone = widget.client.clientPhone;
    final phoneE164 = phone.isNotEmpty
        ? (phone.startsWith('+') ? phone : '+${phone.replaceAll(RegExp(r'\D'), '')}')
        : null;
    // This sheet is closed before the booking sheet opens: capture what we
    // need first — using its context / ref afterwards threw once the RDV
    // was created (widget already disposed).
    final container = ProviderScope.containerOf(context);
    final nav = Navigator.of(context);
    // Tablet panel is not a route: nothing to close.
    if (!widget.embedded) nav.pop();
    showOwnerAddAppointmentSheet(
      nav.context,
      salon: widget.salon,
      teamMembers: team,
      initialClientName: widget.client.clientName,
      initialClientPhoneE164: phoneE164,
      onCreated: () => container.invalidate(ownerAppointmentsRangeProvider),
    );
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  /// Normalise an arbitrary phone string to E.164 (`+212...`) so we can
  /// match Firestore `clientPhone` fields, which are always stored in
  /// that form. Returns empty when there isn't enough material.
  String _normalisePhoneToE164(String raw) {
    if (raw.isEmpty) return '';
    if (raw.startsWith('+')) return raw;
    var digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) return '';
    // Single leading 0 → Moroccan local format (legacy) → +212.
    if (digits.startsWith('0') && digits.length == 10) {
      digits = '212' + digits.substring(1);
    }
    return '+$digits';
  }

  // ── Build ─────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final content = _buildContent(context);
    // Tablet right-hand panel: the parent provides the card + scroll.
    if (widget.embedded) return content;
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.sheet)),
      ),
      child: Column(
        children: [
          // Drag handle
          Container(
            margin: const EdgeInsets.only(top: 10, bottom: 6),
            width: 44, height: 4,
            decoration: BoxDecoration(
              color: AppColors.border,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(22, 8, 22, 32),
              child: content,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildContent(BuildContext context) {
    final l = AppLocalizations.of(context);
    final c = widget.client;
    final currency = widget.salon.currency;
    final tier = _LoyaltyTier.of(c.visitCount);
    final d = _data;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeader(l, c, tier),
        const SizedBox(height: 16),
        _buildActionButtons(l),
        const SizedBox(height: 18),
        if (d == null && _loading)
          const Center(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 32),
              child: CircularProgressIndicator(color: AppColors.green),
            ),
          )
        else if (_error != null)
          _buildErrorBlock(l)
        else if (d != null) ...[
          _buildStats(l, c, currency, d),
          const SizedBox(height: 16),
          SectionLabel(l?.tr('client_detail_details') ?? 'Détails'),
          _buildDetailsRows(l, c),
          const SizedBox(height: 12),
          if (d.reputationCancelRate != null) _buildReputationBadge(l, d),
          _buildAppointmentSection(
            l,
            title: l?.tr('client_detail_upcoming_rdv') ?? 'Prochains RDV',
            items: d.upcoming,
            showAll: _showAllUpcoming,
            onToggleShowAll: () => setState(() => _showAllUpcoming = !_showAllUpcoming),
            currency: currency,
            emptyLabel: l?.tr('client_detail_no_upcoming') ?? 'Aucun RDV à venir.',
          ),
          const SizedBox(height: 12),
          _buildAppointmentSection(
            l,
            title: l?.tr('client_detail_past_rdv') ?? 'Historique',
            items: d.past,
            showAll: _showAllPast,
            onToggleShowAll: () => setState(() => _showAllPast = !_showAllPast),
            currency: currency,
            emptyLabel: l?.tr('client_detail_no_past') ?? 'Pas encore de visite.',
          ),
          const SizedBox(height: 12),
          _buildNotesSection(l),
          const SizedBox(height: 16),
          _buildOwnerActions(l),
        ],
      ],
    );
  }

  Widget _buildHeader(AppLocalizations? l, ClientSummaryModel c, _LoyaltyTier tier) {
    final isVip = _data?.isVip == true;
    return Column(
      children: [
        Avatar(c.clientName.isNotEmpty ? c.clientName : '?', size: 80, serif: true),
        const SizedBox(height: 10),
        Text(
          c.clientName,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: AppText.title(25),
        ),
        if (c.clientEmail != null && c.clientEmail!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(c.clientEmail!, textAlign: TextAlign.center, style: AppText.muted(13)),
          ),
        const SizedBox(height: 10),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 6,
          runSpacing: 6,
          children: [
            if (isVip)
              Pill(
                l?.tr('client_tier_vip') ?? 'VIP',
                icon: Icons.workspace_premium_outlined,
                bg: AppColors.greenDark,
                fg: AppColors.gold,
                height: 26,
              ),
            Pill(
              (l?.tr('client_tier_level') ?? 'Palier {tier}').replaceAll('{tier}', tier.label(l)),
              bg: tier.bg,
              fg: tier.fg,
              height: 26,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildActionButtons(AppLocalizations? l) {
    return Row(
      children: [
        Expanded(
          child: SoftButton(
            l?.tr('client_detail_message') ?? 'Message',
            icon: FontAwesomeIcons.whatsapp.data,
            iconColor: AppColors.whatsapp,
            onTap: _openWhatsApp,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: PrimaryButton(
            l?.tr('client_detail_book_now') ?? 'Réserver',
            icon: Icons.calendar_today_outlined,
            height: 48,
            onTap: _openBookNow,
          ),
        ),
      ],
    );
  }

  Widget _buildStats(AppLocalizations? l, ClientSummaryModel c, String currency, _ClientDetailData d) {
    final tiles = [
      _StatCard(
        label: l?.tr('client_detail_upcoming') ?? 'Prochains',
        value: '${d.upcoming.length}',
      ),
      _StatCard(
        label: l?.tr('client_detail_loyalty_balance') ?? 'Fidélité',
        value: CurrencyHelper.format(d.loyaltyBalance, currency),
      ),
      _StatCard(
        label: l?.tr('client_detail_total_spent') ?? 'Total dépensé',
        value: CurrencyHelper.format(c.totalSpent, currency),
      ),
      _StatCard(
        label: l?.tr('client_detail_avg_basket') ?? 'Panier moyen',
        value: CurrencyHelper.format(c.averageBasket, currency),
      ),
    ];
    Widget row(List<Widget> items) => Row(
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(child: items[i]),
            ],
          ],
        );
    // Tablet panel: one row of 4. Phone sheet: 2 × 2.
    if (widget.embedded) return row(tiles);
    return Column(
      children: [
        row(tiles.sublist(0, 2)),
        const SizedBox(height: 8),
        row(tiles.sublist(2)),
      ],
    );
  }

  Widget _buildDetailsRows(AppLocalizations? l, ClientSummaryModel c) {
    final memberSince = DateFormat('MMM yyyy').format(c.firstVisit);
    final lastVisitDays = DateTime.now().difference(c.lastVisit).inDays;
    final lastVisit = lastVisitDays == 0
        ? l?.tr('clients_today') ?? "Aujourd'hui"
        : lastVisitDays == 1
            ? l?.tr('clients_yesterday') ?? 'Hier'
            : (l?.tr('clients_days_ago') ?? 'Il y a {days} jours').replaceAll('{days}', '$lastVisitDays');
    final rows = <Widget>[
      if (c.clientPhone.isNotEmpty)
        _detailRow(
          l?.tr('client_detail_whatsapp') ?? 'WhatsApp',
          c.clientPhone,
          icon: FontAwesomeIcons.whatsapp.data,
          trailingColor: AppColors.green,
          onTap: _openWhatsApp,
        ),
      _detailRow(l?.tr('client_detail_member_since') ?? 'Membre depuis', memberSince),
      _detailRow(l?.tr('client_detail_last_visit') ?? 'Dernière visite', lastVisit),
      _detailRow(l?.tr('clients_visits_count_short') ?? 'Visites', '${c.visitCount}'),
      _detailRow(l?.tr('client_detail_fav_service') ?? 'Service favori', c.favoriteService),
    ];
    return Column(
      children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) const Divider(height: 1, thickness: 1, color: AppColors.divider),
          rows[i],
        ],
      ],
    );
  }

  Widget _detailRow(String label, String value, {IconData? icon, Color? trailingColor, VoidCallback? onTap}) {
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 46),
      child: Row(
        children: [
          Text(label, style: AppText.body(13.5, w: FontWeight.w600, c: AppColors.textMuted)),
          const SizedBox(width: 12),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 14, color: AppColors.whatsapp),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    value,
                    textAlign: TextAlign.right,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.body(14, w: FontWeight.w700, c: trailingColor ?? AppColors.greenDeep),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return row;
    return InkWell(onTap: onTap, borderRadius: BorderRadius.circular(8), child: row);
  }

  Widget _buildReputationBadge(AppLocalizations? l, _ClientDetailData d) {
    final rate = d.reputationCancelRate ?? 0;
    final total = d.reputationTotal ?? 0;
    if (total < 3) return const SizedBox.shrink();
    final isRisky = rate >= 30;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: InfoBox(
        icon: isRisky ? Icons.warning_amber_rounded : Icons.shield_outlined,
        bg: isRisky ? AppColors.redBg : AppColors.greenLight,
        fg: isRisky ? AppColors.redFg : AppColors.greenOk,
        text: isRisky
            ? (l?.tr('client_detail_reputation_risky') ??
                    '{rate}% d\'annulation sur {total} RDV cross-salon')
                .replaceAll('{rate}', '$rate')
                .replaceAll('{total}', '$total')
            : (l?.tr('client_detail_reputation_good') ??
                    'Client fiable · {rate}% annulation ({total} RDV cumul)')
                .replaceAll('{rate}', '$rate')
                .replaceAll('{total}', '$total'),
      ),
    );
  }

  Widget _buildAppointmentSection(
    AppLocalizations? l, {
    required String title,
    required List<AppointmentModel> items,
    required bool showAll,
    required VoidCallback onToggleShowAll,
    required String currency,
    required String emptyLabel,
  }) {
    final visible = showAll ? items : items.take(3).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(title, count: items.isNotEmpty ? items.length : null),
        if (items.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(emptyLabel, style: AppText.muted(13)),
          ),
        ...visible.map((a) => _appointmentRow(a, currency)),
        if (items.length > 3)
          Align(
            alignment: Alignment.centerLeft,
            child: LinkText(
              showAll
                  ? (l?.tr('common_show_less') ?? 'Voir moins')
                  : (l?.tr('common_show_more') ?? 'Voir tout ({count})')
                      .replaceAll('{count}', '${items.length}'),
              onTap: onToggleShowAll,
            ),
          ),
      ],
    );
  }

  Widget _appointmentRow(AppointmentModel a, String currency) {
    // `dateTime` is wall-clock-UTC: formatted as-is, never converted.
    final day = DateFormat('d').format(a.dateTime);
    final month = DateFormat('MMM').format(a.dateTime);
    final when = DateFormat('yyyy · HH:mm').format(a.dateTime);
    final member = a.assignedMemberName;
    final statusColor = switch (a.status) {
      'completed' => AppColors.greenOk,
      'cancelled' => AppColors.redFg,
      'no_show' => AppColors.redFg,
      _ => AppColors.green,
    };
    return ListRow(
      padding: const EdgeInsets.symmetric(vertical: 6),
      leading: DateBox(day, month),
      title: a.serviceName,
      subtitle: member != null && member.isNotEmpty ? '$when · $member' : when,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7, height: 7,
            decoration: BoxDecoration(shape: BoxShape.circle, color: statusColor),
          ),
          const SizedBox(width: 8),
          Text(
            CurrencyHelper.format(a.price, currency),
            style: AppText.body(14, w: FontWeight.w700),
          ),
        ],
      ),
    );
  }

  Widget _buildNotesSection(AppLocalizations? l) {
    final has = (_data?.ownerNotes ?? '').isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(
          l?.tr('client_detail_owner_notes') ?? 'Notes privées',
          trailing: _notesEditing
              ? null
              : LinkText(
                  has ? (l?.tr('common_edit') ?? 'Modifier') : (l?.tr('common_add') ?? 'Ajouter'),
                  onTap: () => setState(() => _notesEditing = true),
                ),
        ),
        const SizedBox(height: 6),
        if (_notesEditing) ...[
          TextField(
            controller: _notesCtrl,
            maxLines: 4,
            maxLength: 1000,
            style: AppText.body(14.5, w: FontWeight.w600),
            decoration: InputDecoration(
              hintText: l?.tr('client_detail_notes_hint') ?? 'Préférences, infos utiles…',
              fillColor: AppColors.cream,
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: SoftButton(
                  l?.tr('common_cancel') ?? 'Annuler',
                  height: 44,
                  onTap: () {
                    setState(() {
                      _notesEditing = false;
                      _notesCtrl.text = _data?.ownerNotes ?? '';
                    });
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: PrimaryButton(
                  l?.tr('common_save') ?? 'Enregistrer',
                  height: 44,
                  onTap: _saveNotes,
                ),
              ),
            ],
          ),
        ] else
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: AppColors.cream,
              borderRadius: BorderRadius.circular(AppRadius.field),
            ),
            child: Text(
              has
                  ? _data!.ownerNotes!
                  : (l?.tr('client_detail_notes_empty') ?? 'Aucune note pour ce client.'),
              style: has
                  ? AppText.body(14, w: FontWeight.w600, h: 1.4)
                  : AppText.muted(13.5).copyWith(fontStyle: FontStyle.italic),
            ),
          ),
      ],
    );
  }

  Widget _buildOwnerActions(AppLocalizations? l) {
    final d = _data!;
    return Row(
      children: [
        Expanded(
          child: _vipToggling
              ? Container(
                  height: 48,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppColors.beige,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: const SizedBox(
                    width: 18, height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.green),
                  ),
                )
              : SoftButton(
                  d.isVip
                      ? (l?.tr('client_detail_unmark_vip') ?? 'Retirer VIP')
                      : (l?.tr('client_detail_mark_vip') ?? 'Marquer VIP'),
                  icon: d.isVip ? Icons.workspace_premium_rounded : Icons.workspace_premium_outlined,
                  bg: d.isVip ? AppColors.greenDark : AppColors.beige,
                  fg: d.isVip ? AppColors.gold : AppColors.greenDeep,
                  onTap: _toggleVip,
                ),
        ),
        if (!d.isBlocked) ...[
          const SizedBox(width: 8),
          Expanded(
            child: DangerButton(
              l?.tr('clients_block') ?? 'Bloquer',
              icon: Icons.block_rounded,
              onTap: _blockClient,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildErrorBlock(AppLocalizations? l) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InfoBox(
          icon: Icons.error_outline,
          bg: AppColors.redBg,
          fg: AppColors.redFg,
          text: (l?.tr('client_detail_load_error') ?? 'Erreur de chargement : {error}')
              .replaceAll('{error}', _error ?? ''),
        ),
        Align(
          alignment: Alignment.center,
          child: LinkText(
            l?.tr('common_retry') ?? 'Réessayer',
            onTap: () => _refresh(bypassCache: true),
          ),
        ),
      ],
    );
  }
}

/// Compact stat tile (mockup `StatTile flat`): the value scales down so
/// long currency amounts never wrap in the 2-/4-column grid.
class _StatCard extends StatelessWidget {
  const _StatCard({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.cream,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, maxLines: 1, style: AppText.display(22)),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.body(12, w: FontWeight.w600, c: AppColors.textMuted),
          ),
        ],
      ),
    );
  }
}
