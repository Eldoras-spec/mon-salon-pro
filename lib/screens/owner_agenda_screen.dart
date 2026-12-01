import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:intl/intl.dart';
import 'package:linked_scroll_controller/linked_scroll_controller.dart';
import 'package:url_launcher/url_launcher.dart';

import '../providers/owner_providers.dart';
import '../providers/owner_tasks_provider.dart';
import '../utils/timezone_helper.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../models/appointment_model.dart';
import '../models/team_member_model.dart';
import '../services/app_localizations.dart';
import '../services/database_service.dart';
import '../utils/currency_helper.dart';
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';
import '../widgets/member_avatar.dart';

const _memberColors = [
  Color(0xFFFDE68A), // amber
  Color(0xFFA7F3D0), // emerald
  Color(0xFFBFDBFE), // blue
  Color(0xFFD9F99D), // lime
  Color(0xFFC4B5FD), // violet
  Color(0xFFFED7AA), // orange
  Color(0xFF99F6E4), // teal
  Color(0xFFFECDD3), // rose
  Color(0xFFFBCFE8), // pink
  Color(0xFFBAE6FD), // sky
  Color(0xFFC7D2FE), // indigo
  Color(0xFFF5D0FE), // fuchsia
  Color(0xFFE2E8F0), // slate
];

const _memberTextColors = [
  Color(0xFF92400E), // amber dark
  Color(0xFF065F46), // emerald dark
  Color(0xFF1E40AF), // blue dark
  Color(0xFF3F6212), // lime dark
  Color(0xFF5B21B6), // violet dark
  Color(0xFFC2410C), // orange dark
  Color(0xFF115E59), // teal dark
  Color(0xFF9F1239), // rose dark
  Color(0xFF9D174D), // pink dark
  Color(0xFF075985), // sky dark
  Color(0xFF3730A3), // indigo dark
  Color(0xFF86198F), // fuchsia dark
  Color(0xFF475569), // slate dark
];

class OwnerAgendaScreen extends ConsumerStatefulWidget {
  final String salonId;
  final String currency;
  const OwnerAgendaScreen({super.key, required this.salonId, this.currency = 'MAD'});

  @override
  ConsumerState<OwnerAgendaScreen> createState() => _OwnerAgendaScreenState();
}

class _OwnerAgendaScreenState extends ConsumerState<OwnerAgendaScreen> {
  final _db = DatabaseService();

  DateTime _selectedDate = DateTime.now();
  DateTime _calendarMonth = DateTime(DateTime.now().year, DateTime.now().month);
  bool _calendarOpen = false;
  List<TeamMemberModel> _members = [];
  List<AppointmentModel> _appointments = [];
  bool _loading = true;
  // Member filter chips (null = every column, "Tous").
  String? _memberFilterId;
  // Local search (client / service): highlights matching blocks and
  // dims the others for the selected day. No extra query.
  bool _searchOpen = false;
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';
  // Day-strip dots: RDV count per 'yyyy-MM-dd' for the weeks already
  // shown (7 count() aggregates per week, cached per Monday key).
  final Map<String, int> _dayCounts = {};
  final Set<String> _loadedWeeks = {};

  // Live Firestore subscription scoped to the SELECTED DAY only. We used
  // to load the full month and filter in memory (plus a parallel dots
  // listener for the calendar overlay), but a 100-RDV salon paid 200+
  // reads on every agenda open for data the owner rarely scrolled
  // through. Day-only is ~5 reads/open with a re-fetch on day change,
  // far cheaper at the cost of losing in-memory swipe.
  StreamSubscription<List<AppointmentModel>>? _selectedDaySub;
  String? _selectedDayKey; // 'yyyy-MM-dd'

  // Timeline config
  // Grid bounds follow the salon's opening hours and stretch to include
  // any RDV outside them (a fixed 8h–22h grid pinned 7:00 / 22:30 RDV to
  // the edges). Defaults 8–22 when hours are unknown.
  int get _startHour {
    var h = 8;
    final hours = ref.read(ownerSalonProvider).valueOrNull?.workingHours;
    if (hours != null) {
      final opens = hours.values
          .whereType<Map>()
          .where((d) => d['isOpen'] == true && d['open'] is String)
          .map((d) => int.tryParse((d['open'] as String).split(':').first))
          .whereType<int>();
      if (opens.isNotEmpty) h = opens.reduce((a, b) => a < b ? a : b);
    }
    for (final a in _appointments) {
      if (a.dateTime.hour < h) h = a.dateTime.hour;
    }
    return h.clamp(0, 23);
  }

  int get _endHour {
    var h = 22;
    final hours = ref.read(ownerSalonProvider).valueOrNull?.workingHours;
    if (hours != null) {
      final closes = hours.values
          .whereType<Map>()
          .where((d) => d['isOpen'] == true && d['close'] is String)
          .map((d) {
            final p = (d['close'] as String).split(':');
            final hh = int.tryParse(p.first) ?? 0;
            final mm = p.length > 1 ? (int.tryParse(p[1]) ?? 0) : 0;
            return mm > 0 ? hh + 1 : hh;
          });
      if (closes.isNotEmpty) h = closes.reduce((a, b) => a > b ? a : b);
    }
    for (final a in _appointments) {
      final end = a.dateTime.add(Duration(minutes: a.durationMinutes));
      final endH = end.minute > 0 ? end.hour + 1 : end.hour;
      if (end.day == a.dateTime.day && endH > h) h = endH;
    }
    return h.clamp(_startHour + 1, 24);
  }

  // Salon wall-clock now (appointment.dateTime is wall-clock-UTC).
  DateTime get _salonNow => TimezoneHelper.salonWallClockNow(
      ref.read(ownerSalonProvider).valueOrNull?.timezone);
  static const double _pixelsPerMinute = 2.5;
  static const double _timeColumnWidth = 48.0;
  static const double _memberColumnWidth = 120.0;

  final ScrollController _verticalController = ScrollController();
  // LinkedScrollControllerGroup keeps the header row and the grid row
  // horizontally in sync without manual jumpTo cascades. Drag in either
  // surface drives both — fixes the iOS overscroll-induced freeze that
  // the previous setState/listener pattern produced.
  final LinkedScrollControllerGroup _hScrollGroup = LinkedScrollControllerGroup();
  late final ScrollController _headerScrollController = _hScrollGroup.addAndGet();
  late final ScrollController _gridScrollController = _hScrollGroup.addAndGet();

  @override
  void initState() {
    super.initState();
    _loadData();
    _loadWeekCounts(_mondayOf(_selectedDate));
  }

  @override
  void dispose() {
    _selectedDaySub?.cancel();
    _searchCtrl.dispose();
    _weekPager.dispose();
    _verticalController.dispose();
    _headerScrollController.dispose();
    _gridScrollController.dispose();
    super.dispose();
  }

  /// One-shot members load + ensure month subscription is active.
  /// Called from initState and as the RefreshIndicator handler.
  ///
  /// `_loading` starts true via the field default and is flipped to false
  /// by the stream listener on its first emission. We DON'T re-toggle
  /// `_loading` here on refresh: the subscription is already live so
  /// `_ensureSelectedMonthSubscription` no-ops, the listener doesn't
  /// re-fire, and `_loading=true` would otherwise stay forever and
  /// freeze the UI in a permanent spinner (RefreshIndicator handles
  /// its own pull-to-refresh spinner separately).
  Future<void> _loadData() async {
    try {
      final members = await _db.getTeamMembersOnce(widget.salonId);
      if (!mounted) return;
      setState(() {
        _members = members.where((m) => m.isActive).toList();
      });
      _ensureSelectedDaySubscription(_selectedDate);
    } catch (e) {
      debugPrint('Agenda load error: $e');
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Re-subscribe to the live appointments stream for [forDate] only.
  /// Cancels any prior subscription. New RDV that lands inside the
  /// visible day will appear instantly via the stream.
  void _ensureSelectedDaySubscription(DateTime forDate) {
    final key = DateFormat('yyyy-MM-dd').format(forDate);
    if (_selectedDayKey == key && _selectedDaySub != null) return;
    _selectedDayKey = key;
    _selectedDaySub?.cancel();
    setState(() => _loading = true);

    // Wall-clock-UTC day window (local DateTime shifted it by the device
    // offset, so evening RDV of UTC+3/+4 salons fell on the next day).
    final start = DateTime.utc(forDate.year, forDate.month, forDate.day);
    final end = start.add(const Duration(days: 1));
    _selectedDaySub = _db
        .streamSalonAppointmentsForRange(widget.salonId, start, end)
        .listen((apts) {
      if (!mounted) return;
      setState(() {
        // Cancelled RDV free their slot — don't draw them as busy blocks.
        _appointments = apts.where((a) => a.status != 'cancelled').toList();
        _loading = false;
        // Live count for the selected day's strip dot.
        _dayCounts[key] = _appointments.length;
      });
    }, onError: (e) {
      debugPrint('Selected-day stream error: $e');
      if (mounted) setState(() => _loading = false);
    });
  }

  /// Update [_selectedDate] and re-subscribe to that day's stream.
  void _selectDate(DateTime date) {
    setState(() => _selectedDate = date);
    _ensureSelectedDaySubscription(date);
    // Picked from the month calendar → bring its week into the strip.
    final page = _weekPageFor(date);
    if (_weekPager.hasClients && (_weekPager.page?.round() ?? page) != page) {
      _weekPager.animateToPage(page,
          duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    }
  }

  // Total height of the timeline
  double get _timelineHeight =>
      (_endHour - _startHour) * 60 * _pixelsPerMinute;

  // Y offset for a given time
  double _yForTime(DateTime dt) {
    final minutes = (dt.hour - _startHour) * 60 + dt.minute;
    return minutes * _pixelsPerMinute;
  }

  List<AppointmentModel> _appointmentsForMember(String memberId) {
    return _appointments
        .where((a) => a.assignedMemberId == memberId)
        .toList();
  }

  List<AppointmentModel> _unassignedAppointments() {
    return _appointments.where((a) => a.assignedMemberId == null).toList();
  }

  String _intlLocale(BuildContext ctx) {
    switch (Localizations.localeOf(ctx).languageCode) {
      case 'fr': return 'fr_FR';
      case 'es': return 'es_ES';
      case 'ar': return 'ar';
      default: return 'en_US';
    }
  }

  Future<void> _shareAgenda() async {
    final l = AppLocalizations.of(context);
    final dateLabel =
        DateFormat('EEEE d MMMM yyyy', _intlLocale(context)).format(_selectedDate);
    final buf = StringBuffer();
    buf.writeln('📅 ${(l?.tr('agenda_share_title') ?? 'Planning du {date}').replaceAll('{date}', dateLabel)}');
    buf.writeln('─────────────────────');

    if (_appointments.isEmpty) {
      buf.writeln(l?.tr('agenda_no_appointments') ?? 'Aucun rendez-vous prévu.');
    } else {
      for (final m in _members) {
        final memberAppts = _appointmentsForMember(m.id);
        if (memberAppts.isEmpty) continue;
        memberAppts.sort((a, b) => a.dateTime.compareTo(b.dateTime));
        buf.writeln('\n👤 ${m.name}');
        for (final a in memberAppts) {
          final start = DateFormat('HH:mm').format(a.dateTime);
          final end = DateFormat('HH:mm')
              .format(a.dateTime.add(Duration(minutes: a.durationMinutes)));
          final client = a.clientName ?? (l?.tr('agenda_client') ?? 'Client');
          buf.writeln('  ⏰ $start - $end | ${a.serviceName} | $client');
        }
      }
      final unassigned = _unassignedAppointments();
      if (unassigned.isNotEmpty) {
        unassigned.sort((a, b) => a.dateTime.compareTo(b.dateTime));
        buf.writeln('\n📌 ${l?.tr('agenda_unassigned') ?? 'Non assigné'}');
        for (final a in unassigned) {
          final start = DateFormat('HH:mm').format(a.dateTime);
          final client = a.clientName ?? (l?.tr('agenda_client') ?? 'Client');
          buf.writeln('  ⏰ $start | ${a.serviceName} | $client');
        }
      }
    }

    buf.writeln('\n─────────────────────');
    buf.writeln((l?.tr('agenda_share_total') ?? 'Total : {count} RDV').replaceAll('{count}', '${_appointments.length}'));

    await Clipboard.setData(ClipboardData(text: buf.toString()));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(l?.tr('agenda_planning_copied') ?? 'Planning copié ! Collez-le dans WhatsApp ou SMS.'),
        ),
      );
    }
  }

  bool get _isTablet => isTablet(context);

  /// Web dashboard (mouse, wide window).
  bool get _isWide => _isTablet && MediaQuery.sizeOf(context).width >= 1100;

  Future<void> _refreshAll() async {
    _loadedWeeks.clear();
    final page = _weekPager.hasClients
        ? (_weekPager.page?.round() ?? _weekPageFor(_selectedDate))
        : _weekPageFor(_selectedDate);
    unawaited(_loadWeekCounts(_mondayForPage(page)));
    await _loadData();
  }

  /// Bottom sheet on phone, centered dialog (max 600 px) on tablet.
  Future<void> _showSheet(Widget Function(BuildContext ctx) builder) {
    if (_isTablet) {
      return showDialog<void>(
        context: context,
        builder: (ctx) => Dialog(
          insetPadding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600, maxHeight: 760),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(26, 22, 26, 24),
              child: builder(ctx),
            ),
          ),
        ),
      );
    }
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 24),
          child: builder(ctx),
        ),
      ),
    );
  }

  Widget _sheetHeader(BuildContext ctx, Widget title, {Widget? leading}) {
    return Row(
      children: [
        if (leading != null) ...[leading, const SizedBox(width: 12)],
        Expanded(child: title),
        const SizedBox(width: 8),
        RoundIconButton(
          icon: Icons.close_rounded,
          bg: AppColors.beige,
          size: 38,
          onTap: () => Navigator.pop(ctx),
        ),
      ],
    );
  }

  void _toggleCalendar() => setState(() => _calendarOpen = !_calendarOpen);

  // Week strip pages: page [_kWeekBase] = the week of today; swiping
  // moves one week at a time.
  static const int _kWeekBase = 5000;
  late final DateTime _anchorMonday = () {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day - (n.weekday - 1));
  }();
  late final PageController _weekPager =
      PageController(initialPage: _weekPageFor(_selectedDate));

  int _weekPageFor(DateTime d) {
    final monday = DateTime(d.year, d.month, d.day - (d.weekday - 1));
    // Calendar-day difference (DST-safe: compare UTC dates).
    final days = DateTime.utc(monday.year, monday.month, monday.day)
        .difference(DateTime.utc(_anchorMonday.year, _anchorMonday.month, _anchorMonday.day))
        .inDays;
    return _kWeekBase + (days / 7).round();
  }

  DateTime _mondayOf(DateTime d) =>
      DateTime(d.year, d.month, d.day - (d.weekday - 1));

  DateTime _mondayForPage(int page) => DateTime(_anchorMonday.year,
      _anchorMonday.month, _anchorMonday.day + (page - _kWeekBase) * 7);

  /// 'yyyy-MM-dd' built by hand (ASCII digits whatever the locale) — the
  /// same key format the team/unavailability screens write.
  String _isoKey(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// Strip dots: one server-side count() per day of the week (1 read
  /// each), wall-clock-UTC day windows like the day stream. Cancelled RDV
  /// are excluded via the existing (salonId, status, dateTime) index.
  Future<void> _loadWeekCounts(DateTime monday) async {
    final weekKey = _isoKey(monday);
    if (!_loadedWeeks.add(weekKey)) return;
    try {
      final col = FirebaseFirestore.instance.collection('appointments');
      final results = await Future.wait([
        for (var i = 0; i < 7; i++)
          col
              .where('salonId', isEqualTo: widget.salonId)
              .where('status', whereIn: const ['upcoming', 'completed', 'no_show'])
              .where('dateTime',
                  isGreaterThanOrEqualTo: Timestamp.fromDate(
                      DateTime.utc(monday.year, monday.month, monday.day + i)))
              .where('dateTime',
                  isLessThan: Timestamp.fromDate(
                      DateTime.utc(monday.year, monday.month, monday.day + i + 1)))
              .count()
              .get(),
      ]);
      if (!mounted) return;
      setState(() {
        for (var i = 0; i < 7; i++) {
          final key = _isoKey(DateTime(monday.year, monday.month, monday.day + i));
          // The live day stream is authoritative for the selected day.
          if (key == _selectedDayKey && !_loading) continue;
          _dayCounts[key] = results[i].count ?? 0;
        }
      });
    } catch (e) {
      debugPrint('Agenda week counts error: $e');
      _loadedWeeks.remove(weekKey);
    }
  }

  void _toggleSearch() {
    if (_searchOpen) {
      _closeSearch();
    } else {
      setState(() => _searchOpen = true);
    }
  }

  void _closeSearch() {
    FocusScope.of(context).unfocus();
    _searchCtrl.clear();
    setState(() {
      _searchOpen = false;
      _query = '';
    });
  }

  bool _matchesQuery(AppointmentModel a) {
    if (_query.isEmpty) return true;
    return (a.clientName ?? '').toLowerCase().contains(_query) ||
        a.serviceName.toLowerCase().contains(_query);
  }

  String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  String _firstName(String full) {
    final parts = full.trim().split(RegExp(r'\s+'));
    return parts.isEmpty ? full : parts.first;
  }

  /// "Leïla Tazi" → "Leïla T."
  String _shortName(String full) {
    final parts =
        full.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.length < 2) return full.trim();
    return '${parts.first} ${parts.last.characters.first.toUpperCase()}.';
  }

  // Member palette: mid tone (dots), soft pastel (blocks), dark (text).
  Color _memberMid(int i) => Color.lerp(_memberColors[i % _memberColors.length],
      _memberTextColors[i % _memberTextColors.length], 0.45)!;
  Color _memberBg(int i) =>
      Color.alphaBlend(_memberMid(i).withValues(alpha: 0.18), Colors.white);
  Color _memberFg(int i) => _memberTextColors[i % _memberTextColors.length];

  int _colorIndexFor(TeamMemberModel m) =>
      m.agendaColorIndex ?? _members.indexWhere((x) => x.id == m.id);

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tablet = _isTablet;
    final isToday = DateUtils.isSameDay(_selectedDate, DateTime.now());
    final copyLabel = l?.tr('agenda_copy_day') ?? 'Copier le planning du jour';
    final monthLabel =
        _cap(DateFormat('MMMM yyyy', _intlLocale(context)).format(_selectedDate));
    final countLabel = (isToday
            ? (l?.tr('agenda_today_count') ?? "{count} RDV aujourd'hui")
            : (l?.tr('agenda_count') ?? '{count} RDV'))
        .replaceAll('{count}', '${_appointments.length}');
    final subtitle = _loading ? monthLabel : '$monthLabel · $countLabel';
    final hPad = tablet ? 24.0 : 16.0;
    final canPop = Navigator.canPop(context);

    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          color: AppColors.green,
          onRefresh: _refreshAll,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── Header ──
              Padding(
                padding: EdgeInsets.fromLTRB(hPad, tablet ? 20 : 10, hPad, 0),
                child: Row(
                  children: [
                    // Phone: pushed page → back button. Tablet: embedded in
                    // the sidebar shell → no leading.
                    if (!tablet && canPop) ...[
                      RoundIconButton(
                        icon: Icons.chevron_left_rounded,
                        onTap: () => Navigator.pop(context),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: _toggleCalendar,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              l?.tr('agenda_title') ?? 'Agenda',
                              style: AppText.title(tablet ? 32 : 30),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 2),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    subtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppText.body(13.5,
                                        w: FontWeight.w600, c: AppColors.textMuted),
                                  ),
                                ),
                                const SizedBox(width: 2),
                                Icon(
                                  _calendarOpen
                                      ? Icons.keyboard_arrow_up_rounded
                                      : Icons.keyboard_arrow_down_rounded,
                                  size: 18,
                                  color: AppColors.textMuted,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (_isWide) ...[
                      SizedBox(
                        width: 240,
                        child: TextField(
 inputFormatters: [LengthLimitingTextInputFormatter(2000)],
                          controller: _searchCtrl,
                          onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
                          style: AppText.body(14, w: FontWeight.w600),
                          decoration: InputDecoration(
                            isDense: true,
                            hintText: l?.tr('common_search') ?? 'Rechercher…',
                            filled: true,
                            fillColor: AppColors.white,
                            prefixIcon: const Icon(Icons.search_rounded, size: 18, color: AppColors.textMuted),
                            suffixIcon: _query.isEmpty
                                ? null
                                : IconButton(
                                    icon: const Icon(Icons.close_rounded, size: 18, color: AppColors.textMuted),
                                    onPressed: _closeSearch,
                                  ),
                            contentPadding: const EdgeInsets.symmetric(vertical: 13),
                            border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(999),
                                borderSide: const BorderSide(color: AppColors.border)),
                            enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(999),
                                borderSide: const BorderSide(color: AppColors.border)),
                            focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(999),
                                borderSide: const BorderSide(color: AppColors.green, width: 2)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      SoftButton(copyLabel, icon: Icons.copy_rounded, height: 44, expand: false, onTap: _shareAgenda),
                      const SizedBox(width: 8),
                      Tooltip(
                        message: l?.tr('common_refresh') ?? 'Actualiser',
                        child: RoundIconButton(icon: Icons.refresh_rounded, onTap: _refreshAll),
                      ),
                    ] else if (tablet)
                      PrimaryButton(
                        copyLabel,
                        icon: Icons.copy_rounded,
                        color: AppColors.greenDark,
                        height: 44,
                        expand: false,
                        onTap: _shareAgenda,
                      )
                    else
                      Tooltip(
                        message: copyLabel,
                        child: RoundIconButton(
                          icon: Icons.copy_rounded,
                          onTap: _shareAgenda,
                        ),
                      ),
                    if (!_isWide) const SizedBox(width: 10),
                    if (!_isWide)
                    Tooltip(
                      message: l?.tr('appointments_search_hint') ??
                          'Rechercher par client, service…',
                      child: RoundIconButton(
                        icon: _searchOpen ? Icons.close_rounded : Icons.search_rounded,
                        bg: _searchOpen ? AppColors.greenDark : AppColors.white,
                        fg: _searchOpen ? AppColors.cream : AppColors.greenDeep,
                        onTap: _toggleSearch,
                      ),
                    ),
                  ],
                ),
              ),

              // ── Search field ──
              if (_searchOpen && !_isWide)
                Padding(
                  padding: EdgeInsets.fromLTRB(hPad, 12, hPad, 0),
                  child: TextField(
 inputFormatters: [LengthLimitingTextInputFormatter(2000)],
                    controller: _searchCtrl,
                    autofocus: true,
                    textInputAction: TextInputAction.search,
                    onChanged: (v) =>
                        setState(() => _query = v.trim().toLowerCase()),
                    style: AppText.body(14.5, w: FontWeight.w600),
                    decoration: InputDecoration(
                      hintText: l?.tr('appointments_search_hint') ??
                          'Rechercher par client, service…',
                      filled: true,
                      fillColor: AppColors.white,
                      prefixIcon: const Icon(Icons.search_rounded,
                          size: 18, color: AppColors.textMuted),
                      suffixIcon: IconButton(
                        tooltip: l?.tr('common_close') ?? 'Fermer',
                        icon: const Icon(Icons.close_rounded,
                            size: 18, color: AppColors.textMuted),
                        onPressed: _closeSearch,
                      ),
                    ),
                  ),
                ),

              // ── Calendar overlay ──
              if (_calendarOpen)
                Padding(
                  padding: EdgeInsets.fromLTRB(hPad, 12, hPad, 0),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(context).height * 0.45,
                    ),
                    child: AppCard(
                      padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                      child: SingleChildScrollView(child: _buildCalendarOverlay()),
                    ),
                  ),
                ),

              // ── Day strip ──
              Padding(
                padding: EdgeInsets.fromLTRB(hPad - 3, 10, hPad - 3, 0),
                child: _buildDayStrip(tablet),
              ),

              // ── Member filter chips ──
              if (_members.length > 1) ...[
                const SizedBox(height: 4),
                _buildMemberChips(hPad),
              ],

              const SizedBox(height: 10),

              // ── Timeline grid ──
              Expanded(
                child: _loading
                    ? const Center(
                        child: CircularProgressIndicator(color: AppColors.green))
                    // No team: still show the grid when there are (unassigned)
                    // RDV — a solo owner's bookings were invisible here.
                    : (_members.isEmpty && _appointments.isEmpty)
                        ? _buildEmptyState()
                        : tablet
                            ? Padding(
                                padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 20),
                                child: AppCard(
                                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
                                  child: _buildTimelineGrid(tablet),
                                ),
                              )
                            : Padding(
                                padding: EdgeInsets.symmetric(horizontal: hPad - 8),
                                child: _buildTimelineGrid(tablet),
                              ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── Member filter chips ("Tous" + one per member) ─────────────
  Widget _buildMemberChips(double hPad) {
    final l = AppLocalizations.of(context);

    Widget chip({
      required String label,
      required bool active,
      required VoidCallback onTap,
      Widget? leading,
    }) {
      return Material(
        color: active ? AppColors.green : AppColors.white,
        shape: StadiumBorder(
          side: active ? BorderSide.none : const BorderSide(color: AppColors.border),
        ),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Container(
            height: 36,
            padding: EdgeInsets.only(left: leading != null ? 5 : 16, right: 14),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (leading != null) ...[leading, const SizedBox(width: 7)],
                Text(
                  label,
                  style: AppText.body(13, w: FontWeight.w700,
                      c: active ? AppColors.white : AppColors.greenDeep),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: hPad, vertical: 4),
        children: [
          chip(
            label: l?.tr('common_all') ?? 'Tous',
            active: _memberFilterId == null,
            onTap: () => setState(() => _memberFilterId = null),
          ),
          for (final m in _members) ...[
            const SizedBox(width: 8),
            chip(
              label: _firstName(m.name),
              active: _memberFilterId == m.id,
              onTap: () => setState(() =>
                  _memberFilterId = _memberFilterId == m.id ? null : m.id),
              leading: Container(
                width: 26,
                height: 26,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: _memberBg(_colorIndexFor(m)),
                  shape: BoxShape.circle,
                ),
                child: Text(
                  Avatar.initialsOf(m.name),
                  style: AppText.body(10, w: FontWeight.w800,
                      c: _memberFg(_colorIndexFor(m))),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ── Day strip: one week per page, swipe to change week ───────
  Widget _buildDayStrip(bool tablet) {
    final now = DateTime.now();
    final loc = _intlLocale(context);
    final h = tablet ? 70.0 : 66.0;

    Widget day(DateTime date) {
      final selected = DateUtils.isSameDay(date, _selectedDate);
      final today = DateUtils.isSameDay(date, now);
      final key = _isoKey(date);
      final hasAppts = (key == _selectedDayKey && !_loading)
          ? _appointments.isNotEmpty
          : (_dayCounts[key] ?? 0) > 0;
      var wd = DateFormat('EEE', loc).format(date).replaceAll('.', '');
      if (wd.isNotEmpty) wd = wd[0].toUpperCase() + wd.substring(1);
      return GestureDetector(
        onTap: () {
          setState(() => _calendarMonth = DateTime(date.year, date.month));
          _selectDate(date);
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          height: h,
          margin: const EdgeInsets.symmetric(horizontal: 3, vertical: 6),
          decoration: BoxDecoration(
            color: selected ? AppColors.greenDark : AppColors.white,
            borderRadius: BorderRadius.circular(18),
            boxShadow: selected ? AppShadows.hero : AppShadows.card,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                wd,
                maxLines: 1,
                overflow: TextOverflow.clip,
                style: AppText.body(11, w: FontWeight.w600,
                    c: selected ? const Color(0xFFA9C79B) : AppColors.textMuted),
              ),
              const SizedBox(height: 1),
              Text(
                '${date.day}',
                style: AppText.body(tablet ? 18 : 17, w: FontWeight.w800,
                    c: selected
                        ? AppColors.cream
                        : (today ? AppColors.green : AppColors.greenDeep)),
              ),
              // Dot = this day has appointments.
              Container(
                width: 5,
                height: 5,
                margin: const EdgeInsets.only(top: 3),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: !hasAppts
                      ? Colors.transparent
                      : (selected ? AppColors.greenBar : AppColors.green),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final pager = SizedBox(
      height: h + 12,
      child: PageView.builder(
        controller: _weekPager,
        // Card shadows overflow the page bounds.
        clipBehavior: Clip.none,
        onPageChanged: (page) => _loadWeekCounts(_mondayForPage(page)),
        itemBuilder: (_, page) {
          final monday = _mondayForPage(page);
          return Row(children: [
            for (var i = 0; i < 7; i++)
              Expanded(child: day(DateTime(monday.year, monday.month, monday.day + i))),
          ]);
        },
      ),
    );
    if (!_isWide) return pager;
    // Mouse: the week can't be swiped — ‹ › arrows and « Aujourd'hui ».
    final l = AppLocalizations.of(context);
    void go(int dir) => _weekPager.animateToPage(
          (_weekPager.page?.round() ?? _weekPageFor(_selectedDate)) + dir,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
        );
    return Row(children: [
      Tooltip(
        message: l?.tr('agenda_prev_week') ?? 'Semaine précédente',
        child: RoundIconButton(icon: Icons.chevron_left_rounded, bg: AppColors.beige, onTap: () => go(-1)),
      ),
      const SizedBox(width: 6),
      Expanded(child: pager),
      const SizedBox(width: 6),
      Tooltip(
        message: l?.tr('agenda_next_week') ?? 'Semaine suivante',
        child: RoundIconButton(icon: Icons.chevron_right_rounded, bg: AppColors.beige, onTap: () => go(1)),
      ),
      const SizedBox(width: 10),
      SizedBox(
        width: 140,
        child: OutlineButton(
        l?.tr('appointments_filter_today') ?? "Aujourd'hui",
        height: 44,
        onTap: () {
          final now = DateTime.now();
          setState(() => _calendarMonth = DateTime(now.year, now.month));
          _selectDate(now);
        },
      ),
      ),
    ]);
  }

  Widget _buildCalendarOverlay() {
    final now = DateTime.now();
    final firstDay = DateTime(_calendarMonth.year, _calendarMonth.month, 1);
    final lastDay = DateTime(_calendarMonth.year, _calendarMonth.month + 1, 0);
    final startWeekday = firstDay.weekday; // 1=Mon ... 7=Sun
    final daysInMonth = lastDay.day;

    final lang = Localizations.localeOf(context).languageCode;
    final monthNames = switch (lang) {
      'fr' => const ['janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin', 'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.'],
      'es' => const ['ene.', 'feb.', 'mar.', 'abr.', 'may.', 'jun.', 'jul.', 'ago.', 'sept.', 'oct.', 'nov.', 'dic.'],
      'ar' => const ['ينا.', 'فبر.', 'مار.', 'أبر.', 'مايو', 'يون.', 'يول.', 'أغس.', 'سبت.', 'أكت.', 'نوف.', 'ديس.'],
      _ => const ['Jan.', 'Feb.', 'Mar.', 'Apr.', 'May', 'Jun.', 'Jul.', 'Aug.', 'Sep.', 'Oct.', 'Nov.', 'Dec.'],
    };
    final dayHeaders = switch (lang) {
      'fr' => const ['L', 'M', 'M', 'J', 'V', 'S', 'D'],
      'es' => const ['L', 'M', 'X', 'J', 'V', 'S', 'D'],
      'ar' => const ['إ', 'ث', 'أ', 'خ', 'ج', 'س', 'ح'],
      _ => const ['M', 'T', 'W', 'T', 'F', 'S', 'S'],
    };

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Month navigation
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            IconButton(
              icon: const Icon(Icons.chevron_left_rounded, size: 22, color: AppColors.green),
              onPressed: () {
                setState(() {
                  _calendarMonth = DateTime(_calendarMonth.year, _calendarMonth.month - 1);
                });
              },
            ),
            Text(
              '${monthNames[_calendarMonth.month - 1]} ${_calendarMonth.year}',
              style: AppText.display(17, w: FontWeight.w700),
            ),
            IconButton(
              icon: const Icon(Icons.chevron_right_rounded, size: 22, color: AppColors.green),
              onPressed: () {
                setState(() {
                  _calendarMonth = DateTime(_calendarMonth.year, _calendarMonth.month + 1);
                });
              },
            ),
          ],
        ),

        // Month chips
        SizedBox(
          height: 32,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            itemCount: 12,
            separatorBuilder: (_, _) => const SizedBox(width: 6),
            itemBuilder: (context, i) {
              final isActive = i == _calendarMonth.month - 1;
              return GestureDetector(
                onTap: () {
                  setState(() {
                    _calendarMonth = DateTime(_calendarMonth.year, i + 1);
                  });
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  decoration: BoxDecoration(
                    color: isActive ? AppColors.greenDark : AppColors.beige,
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                  ),
                  child: Text(
                    monthNames[i],
                    style: AppText.body(12,
                        w: isActive ? FontWeight.w700 : FontWeight.w600,
                        c: isActive ? AppColors.cream : AppColors.textMuted),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 10),

        // Day of week headers
        Row(
          children: dayHeaders
              .map((d) => Expanded(
                    child: Center(
                      child: Text(d,
                          style: AppText.body(11, w: FontWeight.w700, c: AppColors.textDisabled)),
                    ),
                  ))
              .toList(),
        ),
        const SizedBox(height: 6),

        // Calendar grid
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 7,
            childAspectRatio: _isTablet ? 1.8 : 1.0,
          ),
          itemCount: ((startWeekday - 1) + daysInMonth + (7 - ((startWeekday - 1 + daysInMonth) % 7)) % 7),
          itemBuilder: (context, index) {
            final dayOffset = index - (startWeekday - 1);
            if (dayOffset < 0 || dayOffset >= daysInMonth) return const SizedBox.shrink();

            final day = dayOffset + 1;
            final date = DateTime(_calendarMonth.year, _calendarMonth.month, day);
            final isSelected = DateUtils.isSameDay(date, _selectedDate);
            final isCurrentDay = DateUtils.isSameDay(date, now);

            return GestureDetector(
              onTap: () {
                setState(() => _calendarOpen = false);
                _selectDate(date);
              },
              child: Center(
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: isSelected ? AppColors.greenDark : null,
                    border: isCurrentDay && !isSelected
                        ? Border.all(color: AppColors.green, width: 1.5)
                        : null,
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    '$day',
                    style: AppText.body(13,
                        w: isSelected || isCurrentDay ? FontWeight.w700 : FontWeight.w500,
                        c: isSelected
                            ? AppColors.cream
                            : isCurrentDay
                                ? AppColors.green
                                : AppColors.greenDeep),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  // ── Grid: column legend + timeline ─────────────────────────────
  Widget _buildTimelineGrid(bool tablet) {
    final unassigned = _unassignedAppointments();
    final filtered = _memberFilterId != null &&
        _members.any((m) => m.id == _memberFilterId);
    final visible = filtered
        ? _members.where((m) => m.id == _memberFilterId).toList()
        : _members;

    // (member, colorIndex, appointments) per visible column. The
    // unassigned column uses colorIndex -1 (neutral beige).
    final cols = <(TeamMemberModel?, int, List<AppointmentModel>)>[
      for (final m in visible)
        (m, _colorIndexFor(m), _appointmentsForMember(m.id)),
      if (!filtered && unassigned.isNotEmpty) (null, -1, unassigned),
    ];

    const double topPadding = 12.0;
    final bottomExtra = tablet ? 12.0 : 72.0;

    return LayoutBuilder(builder: (context, c) {
      final avail = c.maxWidth - _timeColumnWidth;
      // Tablet: every member side by side (wider columns) as long as
      // they fit; phone keeps a horizontal scroll past 2–3 members.
      final minW = tablet ? 110.0 : _memberColumnWidth;
      final colW = cols.isEmpty
          ? avail
          : (avail / cols.length) < minW
              ? minW
              : avail / cols.length;

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (cols.isNotEmpty) _buildColumnLegend(cols, colW),
          Expanded(
            child: SingleChildScrollView(
              controller: _verticalController,
              padding: EdgeInsets.only(bottom: bottomExtra),
              child: SizedBox(
                height: _timelineHeight + topPadding + 8,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildTimeColumn(topPadding),
                    Expanded(
                      child: SingleChildScrollView(
                        controller: _gridScrollController,
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final col in cols)
                              _buildMemberColumn(col.$1, col.$2, col.$3, colW),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    });
  }

  /// Compact legend over each column: colored dot + first name.
  Widget _buildColumnLegend(
      List<(TeamMemberModel?, int, List<AppointmentModel>)> cols, double colW) {
    final l = AppLocalizations.of(context);
    if (_isWide) {
      return SizedBox(
        height: 52,
        child: Row(children: [
          SizedBox(width: _timeColumnWidth),
          Expanded(
            child: SingleChildScrollView(
              controller: _headerScrollController,
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final col in cols)
                  SizedBox(
                    width: colW,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Row(children: [
                        col.$1 != null
                            ? MemberAvatar(name: col.$1!.name, photoUrl: col.$1!.photoUrl, radius: 15)
                            : const CircleAvatar(
                                radius: 15,
                                backgroundColor: AppColors.orangeBg,
                                child: Text('?', style: TextStyle(color: AppColors.orangeFg, fontWeight: FontWeight.w700)),
                              ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                            Text(
                              col.$1 != null
                                  ? _firstName(col.$1!.name)
                                  : (l?.tr('agenda_unassigned') ?? 'Non assigné'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.body(13.5, w: FontWeight.w700),
                            ),
                            Text(
                              (l?.tr('agenda_count') ?? '{count} RDV').replaceAll('{count}', '${col.$3.length}'),
                              style: AppText.muted(11.5),
                            ),
                          ]),
                        ),
                      ]),
                    ),
                  ),
              ]),
            ),
          ),
        ]),
      );
    }
    return SizedBox(
      height: 28,
      child: Row(
        children: [
          SizedBox(width: _timeColumnWidth),
          Expanded(
            child: SingleChildScrollView(
              controller: _headerScrollController,
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final col in cols)
                    SizedBox(
                      width: colW,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: col.$1 != null
                                    ? _memberMid(col.$2)
                                    : AppColors.textDisabled,
                              ),
                            ),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                col.$1 != null
                                    ? _firstName(col.$1!.name)
                                    : (l?.tr('agenda_unassigned') ?? 'Non assigné'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppText.body(_isTablet ? 12.5 : 12,
                                    w: FontWeight.w600, c: AppColors.textMuted),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTimeColumn(double topPadding) {
    final l = AppLocalizations.of(context);
    final hourFmt = l?.tr('agenda_hour_label') ?? '{h}h';
    final showNow = DateUtils.isSameDay(_selectedDate, _salonNow);
    final now = _salonNow;
    final nowTop = _yForTime(now);
    return SizedBox(
      width: _timeColumnWidth,
      height: _timelineHeight + topPadding,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (int h = _startHour; h <= _endHour; h++)
            Positioned(
              top: topPadding + (h - _startHour) * 60 * _pixelsPerMinute - 7,
              left: 0,
              right: 8,
              child: Text(
                hourFmt.replaceAll('{h}', '$h'),
                textAlign: TextAlign.right,
                style: AppText.body(11, w: FontWeight.w600, c: AppColors.textDisabled),
              ),
            ),
          // "Now" pill (salon wall-clock), aligned with the red line drawn
          // across the member columns.
          if (showNow && nowTop >= 0 && nowTop <= _timelineHeight)
            Positioned(
              top: topPadding + nowTop - 9,
              left: 0,
              right: 2,
              child: Container(
                height: 18,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.redDot,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Text(
                  DateFormat('H:mm').format(now),
                  style: AppText.body(10, w: FontWeight.w700, c: Colors.white),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildMemberColumn(TeamMemberModel? member, int colorIndex,
      List<AppointmentModel> appts, double width) {
    const double topPadding = 12.0;

    return Container(
      width: width,
      height: _timelineHeight + topPadding,
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(color: AppColors.border.withValues(alpha: 0.7), width: 1),
        ),
      ),
      child: Stack(
        children: [
          // Hour grid lines
          for (int h = _startHour; h <= _endHour; h++)
            Positioned(
              top: topPadding + (h - _startHour) * 60 * _pixelsPerMinute,
              left: 0,
              right: 0,
              child: Container(
                  height: 1, color: AppColors.border.withValues(alpha: 0.8)),
            ),

          // Team unavailability (drawn under the appointments)
          if (member != null) ..._buildUnavailabilityBlocks(member, topPadding),

          // Appointment blocks
          ...appts.map((appt) {
            final top = topPadding + _yForTime(appt.dateTime).clamp(0.0, _timelineHeight);
            final height = (appt.durationMinutes * _pixelsPerMinute)
                .clamp(20.0, _timelineHeight + topPadding - top);
            return Positioned(
              top: top,
              left: 3,
              right: 3,
              height: height,
              child: _buildAppointmentBlock(appt, member != null ? colorIndex : -1, height),
            );
          }),

          // Current time indicator (red line, salon wall-clock)
          if (DateUtils.isSameDay(_selectedDate, _salonNow))
            _buildNowIndicator(),
        ],
      ),
    );
  }

  Widget _buildAppointmentBlock(
      AppointmentModel appt, int colorIndex, double height) {
    final l = AppLocalizations.of(context);
    final assigned = colorIndex >= 0;
    final bg = assigned ? _memberBg(colorIndex) : AppColors.beige;
    final fg = assigned ? _memberFg(colorIndex) : AppColors.secondary600;
    final risk = ref.watch(agendaRiskClientsProvider).valueOrNull?[riskKeyFor(appt)];
    final hasClient = appt.clientName != null && appt.clientName!.trim().isNotEmpty;
    final name = hasClient ? _shortName(appt.clientName!) : appt.serviceName;
    final endTime = appt.dateTime.add(Duration(minutes: appt.durationMinutes));
    final start = DateFormat('H:mm').format(appt.dateTime);
    final end = DateFormat('H:mm').format(endTime);
    final matches = _matchesQuery(appt);
    final dimmed = _query.isNotEmpty && !matches;
    final highlighted = _query.isNotEmpty && matches;

    Widget riskPill() => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _showRiskStats(appt, risk!),
          child: Container(
            height: 16,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AppColors.redFg,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              l?.tr('agenda_risk_short') ?? 'Risque',
              style: AppText.body(9.5, w: FontWeight.w700, c: Colors.white),
            ),
          ),
        );

    final nameStyle = AppText.body(12, w: FontWeight.w800, c: fg);
    final subStyle =
        AppText.body(10.5, w: FontWeight.w500, c: fg.withValues(alpha: 0.85));
    final timeStyle = AppText.body(10.5, w: FontWeight.w800, c: fg);

    // Fill the block line by line with what fits (no overflow stripes).
    const vPad = 5.0;
    final budget = height - vPad * 2;
    final lines = <Widget>[];
    Widget line(String text, TextStyle style) =>
        Text(text, style: style, maxLines: 1, overflow: TextOverflow.ellipsis);

    if (budget < 30) {
      // Tiny block: "9:00 · Leïla T." (+ red dot for risky clients).
      lines.add(Row(children: [
        Expanded(child: line('$start · $name', nameStyle)),
        if (risk != null)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _showRiskStats(appt, risk),
            child: Container(
              width: 9,
              height: 9,
              margin: const EdgeInsets.only(left: 3),
              decoration: const BoxDecoration(
                  color: AppColors.redFg, shape: BoxShape.circle),
            ),
          ),
      ]));
    } else {
      var used = 16.0;
      lines.add(line(name, nameStyle));
      if (risk != null && budget - used >= 18 + 14) {
        lines.add(Padding(
          padding: const EdgeInsets.only(top: 2, bottom: 1),
          child: Align(alignment: AlignmentDirectional.centerStart, child: riskPill()),
        ));
        used += 19;
      } else if (risk != null) {
        // No room for the pill: keep the risk reachable via a dot.
        lines[0] = Row(children: [
          Expanded(child: line(name, nameStyle)),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _showRiskStats(appt, risk),
            child: Container(
              width: 9,
              height: 9,
              margin: const EdgeInsets.only(left: 3),
              decoration: const BoxDecoration(
                  color: AppColors.redFg, shape: BoxShape.circle),
            ),
          ),
        ]);
      }
      final remaining = budget - used;
      if (hasClient && remaining >= 30) {
        lines.add(line(appt.serviceName, subStyle));
        lines.add(line(remaining >= 46 ? '$start – $end' : start, timeStyle));
      } else if (remaining >= 14) {
        lines.add(line(
            hasClient ? '$start · ${appt.serviceName}' : '$start – $end', timeStyle));
      }
    }

    return AnimatedOpacity(
      duration: const Duration(milliseconds: 150),
      opacity: dimmed ? 0.28 : 1,
      child: GestureDetector(
        onTap: () => _showAppointmentDetails(
            appt, assigned ? _memberMid(colorIndex) : AppColors.secondary200),
        child: Container(
          width: double.infinity,
          height: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: vPad),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(12),
            border: highlighted
                ? Border.all(color: fg, width: 1.5)
                : (!assigned ? Border.all(color: const Color(0xFFCFCAC0)) : null),
          ),
          clipBehavior: Clip.hardEdge,
          // Non-scrollable wrapper: clips any rounding overflow silently.
          child: SingleChildScrollView(
            physics: const NeverScrollableScrollPhysics(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: lines,
            ),
          ),
        ),
      ),
    );
  }

  /// Hatched blocks for the member's unavailability on [_selectedDate]
  /// (same 'YYYY-MM-DD' wall-clock key as the team/unavailability
  /// screens): full day (recurring day off or unavailable date) or
  /// "HH:mm-HH:mm" slots.
  List<Widget> _buildUnavailabilityBlocks(TeamMemberModel m, double topPadding) {
    final l = AppLocalizations.of(context);
    final unavailable = l?.tr('unavailability_legend_unavailable') ?? 'Indisponible';

    if (m.isUnavailableOnDate(_selectedDate)) {
      final label = l?.tr('agenda_unavailable_full_day') ?? 'Indisponible · journée';
      return [
        Positioned(
          top: topPadding,
          left: 3,
          right: 3,
          height: _timelineHeight,
          child: _unavailabilityBlock(
            label,
            full: true,
            onTap: () => _showUnavailabilityInfo('${m.name} · $label'),
          ),
        ),
      ];
    }

    int? parse(String hm) {
      final p = hm.trim().split(':');
      if (p.length != 2) return null;
      final h = int.tryParse(p[0]);
      final mm = int.tryParse(p[1]);
      if (h == null || mm == null) return null;
      return h * 60 + mm;
    }

    final gridStart = _startHour * 60;
    final gridEnd = _endHour * 60;
    final blocks = <Widget>[];
    for (final slot in m.unavailableSlots[_isoKey(_selectedDate)] ?? const <String>[]) {
      final parts = slot.split('-');
      if (parts.length != 2) continue;
      final from = parse(parts[0]);
      final to = parse(parts[1]);
      if (from == null || to == null) continue;
      final s = from.clamp(gridStart, gridEnd);
      final e = to.clamp(gridStart, gridEnd);
      if (e <= s) continue;
      final top = topPadding + (s - gridStart) * _pixelsPerMinute;
      final height = (e - s) * _pixelsPerMinute;
      final range = '${parts[0].trim()}–${parts[1].trim()}';
      blocks.add(Positioned(
        top: top,
        left: 3,
        right: 3,
        height: height,
        child: _unavailabilityBlock(
          height >= 22 ? unavailable : null,
          onTap: () => _showUnavailabilityInfo('${m.name} · $unavailable · $range'),
        ),
      ));
    }
    return blocks;
  }

  Widget _unavailabilityBlock(String? label,
      {bool full = false, required VoidCallback onTap}) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: CustomPaint(
          painter: const _HatchPainter(),
          child: Container(
            alignment: full ? Alignment.topCenter : Alignment.center,
            padding: EdgeInsets.fromLTRB(6, full ? 12 : 2, 6, 2),
            child: label == null
                ? null
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.lock_outline_rounded,
                          size: 12, color: AppColors.textMuted),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.body(10.5,
                              w: FontWeight.w600, c: AppColors.textMuted),
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  void _showUnavailabilityInfo(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(text,
            style: AppText.body(14, w: FontWeight.w600, c: AppColors.cream)),
        backgroundColor: AppColors.greenDark,
        duration: const Duration(seconds: 2),
      ));
  }

  Widget _buildNowIndicator() {
    final now = _salonNow;
    final rawTop = _yForTime(now);
    if (rawTop < 0 || rawTop > _timelineHeight) return const SizedBox.shrink();

    return Positioned(
      top: 12.0 + rawTop - 1,
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: Container(height: 2, color: AppColors.redDot),
      ),
    );
  }

  Widget _buildEmptyState() {
    final l = AppLocalizations.of(context);
    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(_isTablet ? 24 : 16, 8, _isTablet ? 24 : 16, 24),
      child: MaxWidth(
        width: 560,
        child: EmptyState(
          icon: Icons.groups_outlined,
          title: l?.tr('agenda_no_team_members') ?? 'Aucun membre dans l\'équipe',
          text: l?.tr('agenda_add_members_hint') ?? 'Ajoutez des membres pour voir le planning',
        ),
      ),
    );
  }

  void _showAppointmentDetails(AppointmentModel appt, Color color) async {
    final l = AppLocalizations.of(context);
    final endTime = appt.dateTime.add(Duration(minutes: appt.durationMinutes));
    final dateStr =
        DateFormat('EEEE d MMMM yyyy', _intlLocale(context)).format(appt.dateTime);
    final capitalDate = dateStr[0].toUpperCase() + dateStr.substring(1);

    // Fetch phone: from appointment field, or from user profile
    String? phone = appt.clientPhone;
    if ((phone == null || phone.isEmpty) &&
        appt.clientId != 'walk-in') {
      phone = await _db.getClientPhone(appt.clientId);
    }

    if (!mounted) return;

    final statusLabel = appt.status == 'upcoming'
        ? (l?.tr('appointments_status_upcoming') ?? 'À venir')
        : appt.status == 'completed'
            ? (l?.tr('appointments_status_completed') ?? 'Terminé')
            : (l?.tr('appointments_status_cancelled') ?? 'Annulé');
    final (statusBg, statusFg) = appt.status == 'upcoming'
        ? (AppColors.blueBg, AppColors.blueFg)
        : appt.status == 'completed'
            ? (AppColors.greenLight, AppColors.greenOk)
            : (AppColors.redBg, AppColors.redFg);

    _showSheet((ctx) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Service name
            _sheetHeader(
              ctx,
              Text(appt.serviceName, style: AppText.title(22)),
              leading: Container(
                width: 5,
                height: 28,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                Pill(statusLabel, bg: statusBg, fg: statusFg, dot: true),
                if (appt.paymentStatus == 'paid')
                  Pill(l?.tr('appt_paid_badge') ?? 'Payé',
                      bg: AppColors.greenLight, fg: AppColors.greenOk, icon: Icons.check_rounded),
                if (appt.paymentStatus == 'deposit_paid')
                  Pill(
                      '${l?.tr('appt_deposit_badge') ?? 'Acompte'} ${CurrencyHelper.format(appt.paymentAmount ?? 0, widget.currency)}',
                      bg: AppColors.amberBg,
                      fg: AppColors.amberFg),
                if (appt.selectedOptions != null)
                  for (final opt in appt.selectedOptions!)
                    Pill(opt, bg: AppColors.greenSoft, fg: AppColors.greenOk),
              ],
            ),
            // No-show risk pill (per-salon or cross-salon)
            Builder(builder: (_) {
              final risk = ref
                  .read(agendaRiskClientsProvider)
                  .valueOrNull?[riskKeyFor(appt)];
              if (risk == null) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Material(
                  color: AppColors.redBg,
                  borderRadius: BorderRadius.circular(16),
                  child: InkWell(
                    onTap: () {
                      Navigator.pop(ctx);
                      _showRiskStats(appt, risk);
                    },
                    borderRadius: BorderRadius.circular(16),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      child: Row(
                        children: [
                          const Icon(Icons.warning_amber_rounded,
                              size: 18, color: AppColors.redFg),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              '${l?.tr('agenda_risk_pill') ?? 'Risque de no-show'} · ${risk.rate}%',
                              style: AppText.body(13, w: FontWeight.w700, c: AppColors.redFg),
                            ),
                          ),
                          const Icon(Icons.chevron_right_rounded,
                              size: 20, color: AppColors.redFg),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }),
            const SizedBox(height: 14),
            // Details
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: AppColors.beige,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                children: [
                  if (appt.clientName != null)
                    _detailRow(Icons.face_outlined, appt.clientName!),
                  if (phone != null && phone.isNotEmpty)
                    Builder(builder: (_) {
                      final wa = phone!;
                      return InkWell(
                        onTap: () {
                          final digits = wa.replaceAll(RegExp(r'\D'), '');
                          launchUrl(
                            Uri.parse('https://wa.me/$digits'),
                            mode: LaunchMode.externalApplication,
                          );
                        },
                        child: _detailRow(FontAwesomeIcons.whatsapp.data, wa,
                            iconColor: AppColors.whatsapp),
                      );
                    }),
                  _detailRow(Icons.calendar_today_outlined, capitalDate),
                  _detailRow(
                    Icons.access_time_rounded,
                    '${DateFormat('HH:mm').format(appt.dateTime)} - ${DateFormat('HH:mm').format(endTime)}  (${appt.durationMinutes} min)',
                  ),
                  if (appt.assignedMemberName != null)
                    _detailRow(Icons.person_outline_rounded, appt.assignedMemberName!),
                  _detailRow(
                    Icons.payments_outlined,
                    CurrencyHelper.format(appt.price, widget.currency),
                    bold: true,
                  ),
                ],
              ),
            ),
            // Assign-employee CTA — only for unassigned upcoming RDV with
            // at least one active team member. The live day stream refreshes
            // the agenda automatically after the write.
            if (appt.assignedMemberId == null &&
                appt.status == 'upcoming' &&
                _members.isNotEmpty) ...[
              const SizedBox(height: 18),
              PrimaryButton(
                l?.tr('agenda_assign_member') ?? 'Assigner un employé',
                icon: Icons.person_add_alt_1_rounded,
                height: 50,
                onTap: () {
                  Navigator.pop(ctx);
                  _showAssignMemberPicker(appt);
                },
              ),
            ],
          ],
        ));
  }

  /// Bottom sheet to pick a team member for an unassigned appointment.
  /// Writes via `assignAppointment`; the live day stream reflects the
  /// change without a manual reload.
  void _showAssignMemberPicker(AppointmentModel appt) {
    final l = AppLocalizations.of(context);
    _showSheet((ctx) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _sheetHeader(
              ctx,
              Text(l?.tr('agenda_assign_member') ?? 'Assigner un employé',
                  style: AppText.title(22)),
            ),
            const SizedBox(height: 14),
            DividedList(
              children: [
                for (final m in _members)
                  InkWell(
                    onTap: () async {
                      Navigator.pop(ctx);
                      try {
                        await _db.assignAppointment(appt.id, m.id, m.name);
                        if (mounted) {
                          showToast(context,
                              '${l?.tr('agenda_assigned_to') ?? 'RDV assigné à'} ${m.name}');
                        }
                      } catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                            content: Text(
                                '${l?.tr('common_error_short') ?? 'Erreur'} : $e'),
                            backgroundColor: AppColors.redFg,
                          ));
                        }
                      }
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      child: Row(
                        children: [
                          MemberAvatar(
                            name: m.name,
                            photoUrl: m.photoUrl,
                            radius: 20,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(m.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppText.body(14.5, w: FontWeight.w700)),
                                Text(
                                  m.role == 'gerant'
                                      ? (l?.tr('team_role_manager') ?? 'Gérant(e)')
                                      : (l?.tr('team_role_member') ?? 'Employé(e)'),
                                  style: AppText.muted(12.5),
                                ),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right_rounded,
                              color: AppColors.textDisabled),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ));
  }

  Widget _detailRow(IconData icon, String text, {Color? iconColor, bool bold = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Icon(icon, size: 17, color: iconColor ?? AppColors.textMuted),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: AppText.body(14, w: bold ? FontWeight.w700 : FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  void _showRiskStats(AppointmentModel appt, AgendaRiskInfo risk) {
    final l = AppLocalizations.of(context);
    final clientLabel = appt.clientName?.isNotEmpty == true
        ? appt.clientName!
        : (l?.tr('agenda_client') ?? 'Client');

    Widget stat(String value, String label, Color valueColor) => Expanded(
          child: Column(
            children: [
              Text(value, style: AppText.display(22, w: FontWeight.w700, c: valueColor)),
              const SizedBox(height: 2),
              Text(label,
                  textAlign: TextAlign.center,
                  style: AppText.body(11.5, w: FontWeight.w600, c: AppColors.textMuted)),
            ],
          ),
        );

    _showSheet((ctx) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _sheetHeader(
              ctx,
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l?.tr('agenda_risk_pill') ?? 'Risque de no-show',
                      style: AppText.title(20)),
                  const SizedBox(height: 2),
                  Text(clientLabel, style: AppText.muted(13)),
                ],
              ),
              leading: const IconTile(Icons.warning_amber_rounded,
                  bg: AppColors.redBg, fg: AppColors.redFg, size: 44, radius: 22),
            ),
            const SizedBox(height: 12),
            Pill('${risk.rate}%', bg: AppColors.redBg, fg: AppColors.redFg, height: 28),
            if (risk.isCrossSalon) ...[
              const SizedBox(height: 12),
              InfoBox(
                icon: Icons.travel_explore_rounded,
                bg: AppColors.blueBg,
                fg: AppColors.blueFg,
                text: l?.tr('noshow_cross_salon_hint') ??
                    'Historique cumulé sur d\'autres salons (jamais venu chez vous)',
              ),
            ],
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
              decoration: BoxDecoration(
                color: AppColors.beige,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Row(
                children: [
                  stat(
                    '${risk.totalPast}',
                    risk.isCrossSalon
                        ? (l?.tr('noshow_past_total_global') ?? 'RDV totaux')
                        : (l?.tr('noshow_past_total') ?? 'RDV passés'),
                    AppColors.greenDeep,
                  ),
                  Container(width: 1, height: 34, color: AppColors.border),
                  stat(
                    '${risk.cancelledPast}',
                    l?.tr('noshow_past_cancelled') ?? 'Annulés',
                    AppColors.redFg,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            InfoBox(
              icon: Icons.lightbulb_outline_rounded,
              text: l?.tr('agenda_risk_advice') ??
                  'Conseil : appelez le client pour confirmer le RDV ou demandez une avance pour sécuriser sa venue.',
            ),
          ],
        ));
  }
}

/// Light diagonal hatching for unavailability blocks.
class _HatchPainter extends CustomPainter {
  const _HatchPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = AppColors.beige);
    final stripe = Paint()
      ..color = AppColors.border
      ..strokeWidth = 1.4;
    for (double x = -size.height; x < size.width; x += 9) {
      canvas.drawLine(Offset(x, size.height), Offset(x + size.height, 0), stripe);
    }
  }

  @override
  bool shouldRepaint(covariant _HatchPainter oldDelegate) => false;
}
