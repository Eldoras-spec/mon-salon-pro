import 'dart:async';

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
  // Phone-only member filter (null = all columns).
  String? _memberFilter;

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
    final hours = ref.read(ownerSalonProvider).value?.workingHours;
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
    final hours = ref.read(ownerSalonProvider).value?.workingHours;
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
      ref.read(ownerSalonProvider).value?.timezone);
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
  }

  @override
  void dispose() {
    _selectedDaySub?.cancel();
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

  String get _fullDateLabel {
    final f = DateFormat('EEE d MMMM', _intlLocale(context)).format(_selectedDate);
    return f[0].toUpperCase() + f.substring(1);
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

  bool get _isTablet => MediaQuery.sizeOf(context).shortestSide >= 600;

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

  void _shiftWeek(int days) {
    final d = DateTime(_selectedDate.year, _selectedDate.month, _selectedDate.day + days);
    setState(() => _calendarMonth = DateTime(d.year, d.month));
    _selectDate(d);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tablet = _isTablet;
    final isToday = DateUtils.isSameDay(_selectedDate, DateTime.now());
    final copyLabel = l?.tr('agenda_copy_day') ?? 'Copier le planning du jour';
    final dayLabel = isToday ? (l?.tr('agenda_today') ?? "Aujourd'hui") : _fullDateLabel;
    final subtitle = _loading
        ? dayLabel
        : '$dayLabel · ${(l?.tr('agenda_count') ?? '{count} RDV').replaceAll('{count}', '${_appointments.length}')}';
    final hPad = tablet ? 24.0 : 16.0;

    return Scaffold(
      backgroundColor: AppColors.cream,
      floatingActionButton: tablet
          ? null
          : PrimaryButton(
              copyLabel,
              icon: Icons.copy_rounded,
              color: AppColors.greenDark,
              height: 46,
              expand: false,
              onTap: _shareAgenda,
            ),
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          color: AppColors.green,
          onRefresh: () async {
            await _loadData();
          },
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
                    if (!tablet) ...[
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
                              style: AppText.title(tablet ? 30 : 28),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.body(13, w: FontWeight.w600, c: AppColors.textMuted),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (tablet) ...[
                      PrimaryButton(
                        copyLabel,
                        icon: Icons.copy_rounded,
                        color: AppColors.greenDark,
                        height: 44,
                        expand: false,
                        onTap: _shareAgenda,
                      ),
                      const SizedBox(width: 10),
                    ],
                    RoundIconButton(
                      icon: _calendarOpen
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.calendar_month_rounded,
                      bg: _calendarOpen ? AppColors.greenDark : AppColors.white,
                      fg: _calendarOpen ? AppColors.cream : AppColors.greenDeep,
                      onTap: _toggleCalendar,
                    ),
                  ],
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
                padding: EdgeInsets.fromLTRB(hPad - 4, 14, hPad - 4, 0),
                child: _buildDayStrip(tablet),
              ),

              // ── Member filter (phone) ──
              if (!tablet && !_loading && _members.length > 1)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: _buildMemberChips(),
                ),

              const SizedBox(height: 12),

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

  // ── Day strip (week of the selected date) ──────────────────────
  Widget _buildDayStrip(bool tablet) {
    final monday = DateTime(_selectedDate.year, _selectedDate.month,
        _selectedDate.day - (_selectedDate.weekday - 1));
    final now = DateTime.now();
    final loc = _intlLocale(context);

    Widget arrow(IconData icon, int delta) => SizedBox(
          width: 30,
          height: tablet ? 70 : 64,
          child: InkWell(
            borderRadius: BorderRadius.circular(15),
            onTap: () => _shiftWeek(delta),
            child: Icon(icon, size: 22, color: AppColors.textMuted),
          ),
        );

    return Row(
      children: [
        arrow(Icons.chevron_left_rounded, -7),
        for (var i = 0; i < 7; i++)
          Expanded(
            child: Builder(builder: (_) {
              final date = DateTime(monday.year, monday.month, monday.day + i);
              final selected = DateUtils.isSameDay(date, _selectedDate);
              final today = DateUtils.isSameDay(date, now);
              var wd = DateFormat('EEE', loc).format(date).replaceAll('.', '');
              if (wd.isNotEmpty) wd = wd[0].toUpperCase() + wd.substring(1);
              return GestureDetector(
                onTap: () {
                  setState(() => _calendarMonth = DateTime(date.year, date.month));
                  _selectDate(date);
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  height: tablet ? 70 : 64,
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: BoxDecoration(
                    color: selected ? AppColors.greenDark : AppColors.white,
                    borderRadius: BorderRadius.circular(20),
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
                      Text(
                        '${date.day}',
                        style: AppText.body(tablet ? 18 : 17, w: FontWeight.w700,
                            c: selected ? AppColors.cream : AppColors.greenDeep),
                      ),
                      // Dot marks today.
                      Container(
                        width: 4,
                        height: 4,
                        margin: const EdgeInsets.only(top: 3),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: !today
                              ? Colors.transparent
                              : (selected ? AppColors.greenBar : AppColors.green),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
          ),
        arrow(Icons.chevron_right_rounded, 7),
      ],
    );
  }

  // ── Member filter chips (phone) ────────────────────────────────
  Widget _buildMemberChips() {
    final l = AppLocalizations.of(context);
    final active = _activeFilter;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: AppChip(
              l?.tr('common_all') ?? 'Tous',
              active: active == null,
              onTap: () => setState(() => _memberFilter = null),
            ),
          ),
          for (var i = 0; i < _members.length; i++)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: AppChip(
                _members[i].name.trim().split(RegExp(r'\s+')).first,
                active: active == _members[i].id,
                leading: MemberAvatar(
                  name: _members[i].name,
                  photoUrl: _members[i].photoUrl,
                  radius: 14,
                  fontSize: 10,
                  backgroundColor: _memberColors[
                      (_members[i].agendaColorIndex ?? i) % _memberColors.length],
                ),
                onTap: () => setState(() => _memberFilter = _members[i].id),
              ),
            ),
        ],
      ),
    );
  }

  /// Phone-only member filter; ignored on tablet or if the member left.
  String? get _activeFilter {
    if (_isTablet || _memberFilter == null) return null;
    return _members.any((m) => m.id == _memberFilter) ? _memberFilter : null;
  }

  // ── Calendar overlay ──────────────────────────────────────────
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

  // ── Grid: member header + timeline ─────────────────────────────
  Widget _buildTimelineGrid(bool tablet) {
    final unassigned = _unassignedAppointments();
    final filter = _activeFilter;

    // (memberId, colorIndex, appointments) per visible column.
    final cols = <(TeamMemberModel?, int, List<AppointmentModel>)>[
      for (var i = 0; i < _members.length; i++)
        if (filter == null || _members[i].id == filter)
          (
            _members[i],
            _members[i].agendaColorIndex ?? i,
            _appointmentsForMember(_members[i].id),
          ),
      if (unassigned.isNotEmpty && filter == null)
        (null, _members.length, unassigned),
    ];

    const double topPadding = 12.0;
    // Phone: leave room so the floating "copy" button never hides the
    // last hour of the day.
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
          if (cols.isNotEmpty) _buildMemberHeader(cols, colW),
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
                              _buildMemberColumn(col.$1?.id, col.$2, col.$3, colW),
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

  Widget _buildMemberHeader(
      List<(TeamMemberModel?, int, List<AppointmentModel>)> cols, double colW) {
    final l = AppLocalizations.of(context);
    return Container(
      height: 74,
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.border)),
      ),
      child: Row(
        children: [
          // Empty space for time column
          SizedBox(width: _timeColumnWidth),
          // Scrollable member headers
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
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            col.$1 != null
                                ? MemberAvatar(
                                    name: col.$1!.name,
                                    photoUrl: col.$1!.photoUrl,
                                    radius: 17,
                                    backgroundColor: _memberColors[col.$2 % _memberColors.length],
                                  )
                                : Container(
                                    width: 34,
                                    height: 34,
                                    decoration: BoxDecoration(
                                      color: AppColors.beige,
                                      shape: BoxShape.circle,
                                      border: Border.all(color: AppColors.border),
                                    ),
                                    child: const Icon(Icons.help_outline_rounded,
                                        size: 16, color: AppColors.textMuted),
                                  ),
                            const SizedBox(height: 4),
                            Text(
                              col.$1?.name ?? (l?.tr('agenda_unassigned') ?? 'Non assigné'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.body(_isTablet ? 13 : 12, w: FontWeight.w700,
                                  c: col.$1 != null ? AppColors.greenDeep : AppColors.textMuted),
                            ),
                            Text(
                              (l?.tr('agenda_count') ?? '{count} RDV')
                                  .replaceAll('{count}', '${col.$3.length}'),
                              style: AppText.body(10.5, w: FontWeight.w600, c: AppColors.textDisabled),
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
              right: 6,
              child: Text(
                '${h.toString().padLeft(2, '0')}:00',
                textAlign: TextAlign.right,
                style: AppText.body(11, w: FontWeight.w600, c: AppColors.textMuted),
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
                  DateFormat('HH:mm').format(now),
                  style: AppText.body(10, w: FontWeight.w700, c: Colors.white),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildMemberColumn(String? memberId, int colorIndex,
      List<AppointmentModel> appts, double width) {
    final bgColor = memberId != null
        ? _memberColors[colorIndex % _memberColors.length]
        : AppColors.beige;
    final textColor = memberId != null
        ? _memberTextColors[colorIndex % _memberTextColors.length]
        : AppColors.secondary600;

    const double topPadding = 12.0;

    return Container(
      width: width,
      height: _timelineHeight + topPadding,
      decoration: const BoxDecoration(
        border: Border(
          left: BorderSide(color: AppColors.divider, width: 1),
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
              child: Container(height: 1, color: AppColors.border),
            ),

          // Half-hour grid lines (lighter)
          for (int h = _startHour; h < _endHour; h++)
            Positioned(
              top: topPadding + (h - _startHour) * 60 * _pixelsPerMinute + 30 * _pixelsPerMinute,
              left: 0,
              right: 0,
              child: Container(height: 1, color: AppColors.divider),
            ),

          // Appointment blocks
          ...appts.map((appt) {
            final top = topPadding + _yForTime(appt.dateTime).clamp(0.0, _timelineHeight);
            final height =
                (appt.durationMinutes * _pixelsPerMinute).clamp(20.0, _timelineHeight + topPadding - top);
            final endTime =
                appt.dateTime.add(Duration(minutes: appt.durationMinutes));
            final risk = ref
                .watch(agendaRiskClientsProvider)
                .valueOrNull?[riskKeyFor(appt)];
            final hasClient = appt.clientName != null && appt.clientName!.isNotEmpty;
            final timeRange =
                '${DateFormat('HH:mm').format(appt.dateTime)} - ${DateFormat('HH:mm').format(endTime)}';
            final lines = height > 52 ? 3 : (height > 36 ? 2 : 1);

            return Positioned(
              top: top,
              left: 3,
              right: 3,
              height: height,
              child: GestureDetector(
                onTap: () => _showAppointmentDetails(appt, colorIndex),
                child: Stack(
                  children: [
                    Container(
                      width: double.infinity,
                      height: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                      decoration: BoxDecoration(
                        color: bgColor,
                        borderRadius: BorderRadius.circular(10),
                        border: risk != null
                            ? Border.all(color: AppColors.redFg, width: 1.5)
                            : (memberId == null
                                ? Border.all(color: const Color(0xFFCFCAC0))
                                : null),
                      ),
                      clipBehavior: Clip.hardEdge,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Padding(
                            padding: EdgeInsets.only(right: risk != null ? 38 : 0),
                            child: Text(
                              hasClient ? appt.clientName! : appt.serviceName,
                              style: AppText.body(11.5, w: FontWeight.w700, c: textColor),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (lines >= 2)
                            Text(
                              hasClient ? appt.serviceName : timeRange,
                              style: AppText.body(10.5, w: FontWeight.w500,
                                  c: textColor.withValues(alpha: 0.85)),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          if (lines >= 3 && hasClient)
                            Text(
                              timeRange,
                              style: AppText.body(10, w: FontWeight.w700, c: textColor),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                        ],
                      ),
                    ),
                    if (risk != null)
                      Positioned(
                        top: 3,
                        right: 3,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _showRiskStats(appt, risk),
                          child: Container(
                            height: 16,
                            padding: const EdgeInsets.symmetric(horizontal: 5),
                            decoration: BoxDecoration(
                              color: AppColors.redFg,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.warning_amber_rounded,
                                    color: Colors.white, size: 10),
                                const SizedBox(width: 2),
                                Text(
                                  '${risk.rate}%',
                                  style: AppText.body(9.5, w: FontWeight.w700, c: Colors.white),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
          }),

          // Current time indicator (red line, salon wall-clock)
          if (DateUtils.isSameDay(_selectedDate, _salonNow))
            _buildNowIndicator(),
        ],
      ),
    );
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

  void _showAppointmentDetails(AppointmentModel appt, int colorIndex) async {
    final l = AppLocalizations.of(context);
    final endTime = appt.dateTime.add(Duration(minutes: appt.durationMinutes));
    final dateStr =
        DateFormat('EEEE d MMMM yyyy', _intlLocale(context)).format(appt.dateTime);
    final capitalDate = dateStr[0].toUpperCase() + dateStr.substring(1);

    final color = colorIndex < _members.length
        ? _memberColors[colorIndex % _memberColors.length]
        : AppColors.secondary200;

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
                        child: _detailRow(FontAwesomeIcons.whatsapp, wa,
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
