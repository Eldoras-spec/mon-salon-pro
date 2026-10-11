import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/appointment_model.dart';
import '../models/salon_model.dart';
import '../models/team_member_model.dart';
import '../services/app_localizations.dart';
import '../services/database_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../utils/timezone_helper.dart';
import 'ds/responsive.dart';
import 'ds/ui.dart';

// `salon.workingHours` is keyed by lowercase French day names — set this
// way at onboarding (cf owner_onboarding_step3_screen.dart) and used by
// every other screen in the app (owner_appointments_screen.dart,
// member_home_screen.dart, owner_salon_screen.dart). MUST match.
const _dayKeys = [
  'lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche',
];

/// Bottom sheet that lets the owner / employee reschedule an existing
/// appointment. Available slots are filtered against the assigned
/// member's availability (recurring days off, full-day blocks, hourly
/// blocks, existing appointments). Returns true if the appointment was
/// rescheduled, false / null otherwise.
Future<bool?> showRescheduleAppointmentSheet({
  required BuildContext context,
  required AppointmentModel appointment,
  required SalonModel salon,
  required List<TeamMemberModel> teamMembers,
}) {
  // Tablet: centered dialog (max 600 px) instead of a bottom sheet.
  if (isTablet(context)) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 600,
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.9,
          ),
          child: _RescheduleSheet(
            appointment: appointment,
            salon: salon,
            teamMembers: teamMembers,
            asDialog: true,
          ),
        ),
      ),
    );
  }
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => _RescheduleSheet(
      appointment: appointment,
      salon: salon,
      teamMembers: teamMembers,
    ),
  );
}

class _RescheduleSheet extends StatefulWidget {
  const _RescheduleSheet({
    required this.appointment,
    required this.salon,
    required this.teamMembers,
    this.asDialog = false,
  });
  final AppointmentModel appointment;
  final SalonModel salon;
  final List<TeamMemberModel> teamMembers;
  final bool asDialog;

  @override
  State<_RescheduleSheet> createState() => _RescheduleSheetState();
}

class _RescheduleSheetState extends State<_RescheduleSheet> {
  late DateTime _selectedDate;
  String? _selectedTime; // "HH:mm" — null until user picks
  List<AppointmentModel> _dayAppointments = const [];
  bool _loadingSlots = false;
  bool _saving = false;

  TeamMemberModel? get _assignedMember {
    final id = widget.appointment.assignedMemberId;
    if (id == null) return null;
    for (final m in widget.teamMembers) {
      if (m.id == id) return m;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    final dt = widget.appointment.dateTime;
    _selectedDate = DateTime(dt.year, dt.month, dt.day);
    // Pre-fill the existing time so the user sees the current slot
    // highlighted (it is allowed to "pick" the same slot — no-op save).
    _selectedTime =
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    _loadDayAppointments();
  }

  Future<void> _loadDayAppointments() async {
    setState(() => _loadingSlots = true);
    try {
      final appts = await DatabaseService()
          .getSalonAppointmentsForDate(widget.salon.id, _selectedDate);
      // Exclude the current appointment from the busy set so its own slot
      // doesn't appear as conflicting with itself.
      final filtered =
          appts.where((a) => a.id != widget.appointment.id).toList();
      if (mounted) setState(() => _dayAppointments = filtered);
    } catch (_) {
      if (mounted) setState(() => _dayAppointments = const []);
    } finally {
      if (mounted) setState(() => _loadingSlots = false);
    }
  }

  Map<String, dynamic>? _hoursForDate(DateTime d) {
    // Salon-wide closure overrides weekly hours (no slots that day).
    if (widget.salon.isClosedOnDate(d)) return null;
    final key = _dayKeys[d.weekday - 1];
    return widget.salon.workingHours[key] as Map<String, dynamic>?;
  }

  bool _isDayOpen(DateTime d) {
    final h = _hoursForDate(d);
    return h != null && h['isOpen'] == true;
  }

  /// 30-min slots. We do NOT skip past slots when rescheduling to a future
  /// date; for today, we still skip past times (no point booking 13:00
  /// when it's already 15:00).
  List<String> _generateSlots() {
    final h = _hoursForDate(_selectedDate);
    if (h == null || h['isOpen'] != true) return const [];
    final openParts = (h['open'] as String).split(':');
    final closeParts = (h['close'] as String).split(':');
    final openMin = int.parse(openParts[0]) * 60 + int.parse(openParts[1]);
    final closeMin = int.parse(closeParts[0]) * 60 + int.parse(closeParts[1]);
    // Anchor "now" to the SALON timezone, not the device. Otherwise an
    // owner travelling abroad (or testing on an emulator stuck in UTC)
    // sees stale slots from the salon's past or hides slots that are
    // still future from the salon's perspective.
    final salonNow = TimezoneHelper.salonNow(widget.salon.timezone);
    final isToday = _selectedDate.year == salonNow.year &&
        _selectedDate.month == salonNow.month &&
        _selectedDate.day == salonNow.day;
    final nowMin = salonNow.hour * 60 + salonNow.minute;
    final out = <String>[];
    for (int m = openMin; m < closeMin; m += 30) {
      if (isToday && m <= nowMin) continue;
      final hh = m ~/ 60;
      final mm = m % 60;
      out.add('${hh.toString().padLeft(2, '0')}:${mm.toString().padLeft(2, '0')}');
    }
    return out;
  }

  /// Mirror of `_isSlotBlocked` from owner_appointments_screen — but
  /// scoped to the appointment's existing assigned member (if any) and
  /// the appointment's own duration.
  bool _isSlotBlocked(String timeStr) {
    final member = _assignedMember;
    final duration = widget.appointment.durationMinutes;

    final parts = timeStr.split(':');
    final h = int.parse(parts[0]);
    final m = int.parse(parts[1]);
    // Wall-clock-UTC so the conflict comparison against `appt.dateTime`
    // (also wall-clock-UTC) is in the same space — local + later
    // `.toUtc()` would drift by the device's offset.
    final slotStart = DateTime.utc(
        _selectedDate.year, _selectedDate.month, _selectedDate.day, h, m);
    final slotEnd = slotStart.add(Duration(minutes: duration));

    // Walk-in / unassigned: only check salon-level conflicts vs the
    // entire team. We treat any conflicting appointment booked at the
    // same time as blocking only when it overlaps every potential
    // member — i.e., never block. Owners can shuffle later via "Assigner
    // à un membre". The slot is open as long as the salon is open.
    if (member == null) return false;

    // Full-day unavailability (recurring + ad-hoc).
    if (member.isUnavailableOnDate(_selectedDate)) return true;

    // Hourly unavailability.
    final iso = DateFormat('yyyy-MM-dd').format(_selectedDate);
    final unavailSlots = member.unavailableSlots[iso] ?? const [];
    for (final slot in unavailSlots) {
      final sp = slot.split('-');
      if (sp.length != 2) continue;
      final s = sp[0].split(':');
      final e = sp[1].split(':');
      final sMin = int.parse(s[0]) * 60 + int.parse(s[1]);
      final eMin = int.parse(e[0]) * 60 + int.parse(e[1]);
      final startMin = h * 60 + m;
      final endMin = startMin + duration;
      if (startMin < eMin && endMin > sMin) return true;
    }

    // Existing appointments for this member. All operands are now
    // wall-clock-UTC — direct comparison.
    for (final appt in _dayAppointments) {
      if (appt.assignedMemberId != member.id) continue;
      final apptStart = appt.dateTime;
      final apptEnd = apptStart.add(Duration(minutes: appt.durationMinutes));
      if (slotStart.isBefore(apptEnd) && slotEnd.isAfter(apptStart)) return true;
    }

    return false;
  }

  Future<void> _pickDate() async {
    // Bound the pickable range in salon TZ — without this, an owner in a
    // different TZ from the salon could pick a date that's already over
    // from the salon's perspective.
    final today = TimezoneHelper.salonToday(widget.salon.timezone);
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate.isBefore(today) ? today : _selectedDate,
      firstDate: today,
      lastDate: today.add(const Duration(days: 365)),
      selectableDayPredicate: (date) {
        if (!_isDayOpen(date)) return false;
        final m = _assignedMember;
        if (m != null && m.isUnavailableOnDate(date)) return false;
        return true;
      },
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: const ColorScheme.light(
            primary: AppColors.green,
            onPrimary: Colors.white,
            surface: Colors.white,
          ),
        ),
        child: child!,
      ),
    );
    if (picked != null) {
      setState(() {
        _selectedDate = DateTime(picked.year, picked.month, picked.day);
        _selectedTime = null;
      });
      _loadDayAppointments();
    }
  }

  Future<void> _save() async {
    if (_selectedTime == null) return;
    final parts = _selectedTime!.split(':');
    final newDt = DateTime(
      _selectedDate.year,
      _selectedDate.month,
      _selectedDate.day,
      int.parse(parts[0]),
      int.parse(parts[1]),
    );
    final newWallClock = DateTime.utc(
        newDt.year, newDt.month, newDt.day, newDt.hour, newDt.minute);
    if (newWallClock.isAtSameMomentAs(widget.appointment.dateTime)) {
      Navigator.of(context).pop(false);
      return;
    }
    setState(() => _saving = true);
    try {
      await DatabaseService()
          .rescheduleAppointment(widget.appointment.id, newDt);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        final l = AppLocalizations.of(context);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              (l?.tr('common_error') ?? 'Erreur : {error}').replaceAll('{error}', '$e')),
          backgroundColor: AppColors.redFg,
        ));
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final slots = _generateSlots();
    final dateLabel = toBeginningOfSentenceCase(
            DateFormat('EEEE d MMMM', Localizations.localeOf(context).languageCode)
                .format(_selectedDate));
    final memberLabel = _assignedMember?.name ??
        (l?.tr('appointments_no_member') ?? 'Aucun membre assigné');

    return Padding(
      padding: EdgeInsets.only(
        left: 22,
        right: 22,
        top: widget.asDialog ? 22 : 0,
        bottom: (widget.asDialog ? 0 : MediaQuery.of(context).viewInsets.bottom) + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!widget.asDialog)
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(
                  color: const Color(0xFFDDD6CA),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l?.tr('appointments_reschedule_title') ?? 'Modifier l\'horaire',
                      style: AppText.title(23),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${widget.appointment.serviceName} · $memberLabel',
                      style: AppText.muted(13),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              RoundIconButton(
                icon: Icons.close_rounded,
                bg: AppColors.beige,
                size: 40,
                onTap: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: 18),

          // Date row
          SelectBox(
            label: l?.tr('appointments_date_label') ?? 'Date *',
            value: dateLabel,
            icon: Icons.calendar_today_rounded,
            onTap: _pickDate,
          ),
          const SizedBox(height: 18),

          FieldLabel(l?.tr('appointments_pick_time') ?? 'Choisir un horaire'),

          if (_loadingSlots)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: CircularProgressIndicator(color: AppColors.green)),
            )
          else if (slots.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: InfoBox(
                icon: Icons.event_busy_outlined,
                bg: AppColors.redBg,
                fg: AppColors.redFg,
                text: l?.tr('appointments_closed_that_day') ?? 'Salon fermé ce jour-là',
              ),
            )
          else
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 260),
                child: SingleChildScrollView(
                  child: LayoutBuilder(builder: (context, c) {
                    const gap = 8.0;
                    final cols = (c.maxWidth / 84).floor().clamp(4, 7);
                    final w = (c.maxWidth - gap * (cols - 1)) / cols;
                    return Wrap(
                      spacing: gap,
                      runSpacing: gap,
                      children: slots.map((s) {
                        final blocked = _isSlotBlocked(s);
                        final selected = _selectedTime == s;
                        return GestureDetector(
                          onTap: blocked
                              ? null
                              : () => setState(() => _selectedTime = s),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 150),
                            width: w,
                            height: 42,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: blocked
                                  ? const Color(0xFFEFECE6)
                                  : (selected ? AppColors.green : Colors.white),
                              borderRadius: BorderRadius.circular(12),
                              border: blocked || selected
                                  ? null
                                  : Border.all(color: AppColors.border),
                              boxShadow: selected && !blocked ? AppShadows.cta : null,
                            ),
                            child: Text(
                              s,
                              style: AppText.body(13.5,
                                      w: FontWeight.w700,
                                      c: blocked
                                          ? const Color(0xFFB9B3A8)
                                          : (selected
                                              ? Colors.white
                                              : AppColors.greenDeep))
                                  .copyWith(
                                      decoration: blocked
                                          ? TextDecoration.lineThrough
                                          : null),
                            ),
                          ),
                        );
                      }).toList(),
                    );
                  }),
                ),
              ),
            ),

          const SizedBox(height: 20),
          _saving
              ? Container(
                  height: 54,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppColors.green.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(27),
                  ),
                  child: const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white),
                  ),
                )
              : Opacity(
                  opacity: _selectedTime == null ? 0.5 : 1,
                  child: PrimaryButton(
                    l?.tr('common_save') ?? 'Enregistrer',
                    icon: Icons.check_rounded,
                    onTap: _selectedTime == null ? null : _save,
                  ),
                ),
        ],
      ),
    );
  }
}
