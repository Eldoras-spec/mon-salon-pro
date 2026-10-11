import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ui.dart';
import '../services/app_localizations.dart';
import '../services/onboarding_progress.dart';
import 'owner_onboarding_step1_screen.dart' show OnboardingStepScaffold;
import 'owner_onboarding_step5_screen.dart';

class DaySchedule {
  final String dayName;
  bool isOpen;
  TimeOfDay? openTime;
  TimeOfDay? closeTime;

  DaySchedule({
    required this.dayName,
    this.isOpen = true,
    this.openTime = const TimeOfDay(hour: 9, minute: 0),
    this.closeTime = const TimeOfDay(hour: 18, minute: 0),
  });
}

const List<Map<String, String>> _kTimezones = [
  {'label': 'Casablanca (GMT+1)', 'value': 'Africa/Casablanca'},
  {'label': 'Paris (GMT+1/+2)', 'value': 'Europe/Paris'},
  {'label': 'London (GMT+0/+1)', 'value': 'Europe/London'},
  {'label': 'New York (GMT-5/-4)', 'value': 'America/New_York'},
  {'label': 'Chicago (GMT-6/-5)', 'value': 'America/Chicago'},
  {'label': 'Denver (GMT-7/-6)', 'value': 'America/Denver'},
  {'label': 'Los Angeles (GMT-8/-7)', 'value': 'America/Los_Angeles'},
  {'label': 'Dubai (GMT+4)', 'value': 'Asia/Dubai'},
  {'label': 'Riyadh (GMT+3)', 'value': 'Asia/Riyadh'},
  {'label': 'Tokyo (GMT+9)', 'value': 'Asia/Tokyo'},
  {'label': 'Sydney (GMT+10/+11)', 'value': 'Australia/Sydney'},
];

class OwnerOnboardingStep3Screen extends StatefulWidget {
  final Map<String, dynamic> salonData;
  const OwnerOnboardingStep3Screen({super.key, required this.salonData});

  @override
  State<OwnerOnboardingStep3Screen> createState() =>
      _OwnerOnboardingStep3ScreenState();
}

class _OwnerOnboardingStep3ScreenState
    extends State<OwnerOnboardingStep3Screen> {
  // Seeded from step 1 (IP-detected / owner-picked). Hardcoding a default
  // here used to overwrite it, creating every non-Moroccan salon on
  // Casablanca time.
  late String _selectedTimezone =
      (widget.salonData['timezone'] as String?)?.isNotEmpty == true
          ? widget.salonData['timezone'] as String
          : 'Africa/Casablanca';

  final List<DaySchedule> _schedule = [
    DaySchedule(dayName: 'Lundi', isOpen: true),
    DaySchedule(dayName: 'Mardi', isOpen: true),
    DaySchedule(dayName: 'Mercredi', isOpen: true),
    DaySchedule(
      dayName: 'Jeudi',
      isOpen: true,
      closeTime: const TimeOfDay(hour: 20, minute: 0),
    ),
    DaySchedule(
      dayName: 'Vendredi',
      isOpen: true,
      closeTime: const TimeOfDay(hour: 20, minute: 0),
    ),
    DaySchedule(
      dayName: 'Samedi',
      isOpen: true,
      openTime: const TimeOfDay(hour: 10, minute: 0),
      closeTime: const TimeOfDay(hour: 16, minute: 0),
    ),
    DaySchedule(
      dayName: 'Dimanche',
      isOpen: false,
      openTime: const TimeOfDay(hour: 10, minute: 0),
      closeTime: const TimeOfDay(hour: 16, minute: 0),
    ),
  ];

  // ── Timezone ─────────────────────────────────────────────────────────────────

  String get _timezoneLabel =>
      _kTimezones.firstWhere(
        (t) => t['value'] == _selectedTimezone,
        orElse: () => {'label': _selectedTimezone, 'value': _selectedTimezone},
      )['label']!;

  void _showTimezoneSelector() {
    showAdaptiveSheet<void>(
      context,
      title: AppLocalizations.of(context)?.tr('onboarding_step3_timezone') ??
          'Choisir le fuseau horaire',
      heightFactor: 0.75,
      builder: (sheetCtx) => DividedList(
        children: [
          for (final tz in _kTimezones)
            ListRow(
              title: tz['label']!,
              titleColor: tz['value'] == _selectedTimezone
                  ? AppColors.green
                  : null,
              minHeight: 52,
              trailing: tz['value'] == _selectedTimezone
                  ? const Icon(Icons.check_rounded,
                      color: AppColors.green, size: 20)
                  : null,
              onTap: () {
                setState(() => _selectedTimezone = tz['value']!);
                Navigator.pop(sheetCtx);
              },
            ),
        ],
      ),
    );
  }

  // ── Time picker ──────────────────────────────────────────────────────────────

  Future<void> _selectTime(
    BuildContext context,
    DaySchedule day,
    bool isStart,
  ) async {
    final TimeOfDay? picked = await showTimePicker(
      context: context,
      initialTime: isStart
          ? (day.openTime ?? const TimeOfDay(hour: 9, minute: 0))
          : (day.closeTime ?? const TimeOfDay(hour: 18, minute: 0)),
    );
    if (picked != null) {
      setState(() {
        if (isStart) {
          day.openTime = picked;
        } else {
          day.closeTime = picked;
        }
      });
    }
  }

  void _copyMondayToWeekdays() {
    final mon = _schedule[0];
    setState(() {
      for (int i = 1; i <= 4; i++) {
        _schedule[i].isOpen = true;
        _schedule[i].openTime = mon.openTime;
        _schedule[i].closeTime = mon.closeTime;
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(AppLocalizations.of(context)?.tr('onboarding_step3_copied') ?? 'Horaires du lundi copiés vers Mar–Ven'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _handleNext() {
    final updatedData = Map<String, dynamic>.from(widget.salonData);

    final Map<String, dynamic> workingHours = {};
    for (var day in _schedule) {
      if (day.isOpen) {
        workingHours[day.dayName.toLowerCase()] = {
          'isOpen': true,
          'open':
              '${day.openTime!.hour.toString().padLeft(2, '0')}:${day.openTime!.minute.toString().padLeft(2, '0')}',
          'close':
              '${day.closeTime!.hour.toString().padLeft(2, '0')}:${day.closeTime!.minute.toString().padLeft(2, '0')}',
        };
      } else {
        workingHours[day.dayName.toLowerCase()] = {'isOpen': false};
      }
    }

    updatedData['workingHours'] = workingHours;
    updatedData['timezone'] = _selectedTimezone;
    OnboardingProgress.save(step: 5, stepName: 'team', data: updatedData);

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) =>
            OwnerOnboardingStep5Screen(salonData: updatedData),
      ),
    );
  }

  // ── Build ────────────────────────────────────────────────────────────────────

  // Display names only — `DaySchedule.dayName` stays the French storage key
  // (lower-cased into `workingHours`).
  static const _dayKeys = [
    'day_monday',
    'day_tuesday',
    'day_wednesday',
    'day_thursday',
    'day_friday',
    'day_saturday',
    'day_sunday',
  ];

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return OnboardingStepScaffold(
      step: 4,
      stepLabel: l?.tr('onboarding_step3_step') ?? 'Étape 4 sur 6',
      title: l?.tr('onboarding_step3_title') ?? 'Horaires d\'ouverture',
      subtitle: l?.tr('onb_step3_desc') ??
          'Configurez vos horaires d\'ouverture habituels. Vous pourrez les ajuster pour les jours fériés ou événements spéciaux.',
      children: [
        // Timezone card
        AppCard(
          padding: const EdgeInsets.all(12),
          onTap: _showTimezoneSelector,
          child: Row(
            children: [
              const IconTile(Icons.public_rounded,
                  bg: AppColors.greenSoft, fg: AppColors.greenOk),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l?.tr('onboarding_timezone') ?? 'Fuseau horaire',
                        style: AppText.muted(12)),
                    Text(
                      _timezoneLabel,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.body(14.5, w: FontWeight.w700),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                l?.tr('onboarding_step3_timezone_change') ?? 'Changer',
                style: AppText.body(13.5,
                    w: FontWeight.w700, c: AppColors.green),
              ),
            ],
          ),
        ),

        // Days list
        LayoutBuilder(
          builder: (context, constraints) {
            // Day name + toggle + two time chips don't fit on one line on
            // narrow phones (long localized day names, 12 h format).
            final compact = constraints.maxWidth < 420;
            return DividedList(
              children: [
                for (var i = 0; i < _schedule.length; i++)
                  _buildDayRow(i, compact),
              ],
            );
          },
        ),

        // Copy shortcut
        OutlineButton(
          l?.tr('onboarding_step3_copy_monday') ?? 'Copier Lun → Mar–Ven',
          icon: Icons.copy_rounded,
          onTap: _copyMondayToWeekdays,
        ),

        // Actions
        PrimaryButton(
          l?.tr('onboarding_step3_continue') ?? 'Continuer vers l\'équipe',
          icon: Icons.arrow_forward_rounded,
          onTap: _handleNext,
        ),
        Center(
          child: LinkText(
            l?.tr('onboarding_back') ?? 'Retour',
            color: AppColors.textMuted,
            onTap: () => Navigator.maybePop(context),
          ),
        ),
      ],
    );
  }

  Widget _buildDayRow(int index, bool compact) {
    final day = _schedule[index];
    final l = AppLocalizations.of(context);
    final name = Text(
      l?.tr(_dayKeys[index]) ?? day.dayName,
      overflow: TextOverflow.ellipsis,
      style: AppText.body(14,
          w: FontWeight.w700,
          c: day.isOpen ? AppColors.greenDeep : AppColors.textDisabled),
    );
    final toggle = AppToggle(
      value: day.isOpen,
      onChanged: (val) => setState(() => day.isOpen = val),
    );
    final Widget trailing = day.isOpen
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildTimeSelector(
                  day.openTime, () => _selectTime(context, day, true)),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text('–', style: AppText.muted(14)),
              ),
              _buildTimeSelector(
                  day.closeTime, () => _selectTime(context, day, false)),
            ],
          )
        : Text(
            l?.tr('onboarding_step3_closed') ?? 'Fermé',
            style: AppText.body(13.5,
                w: FontWeight.w600, c: AppColors.textDisabled),
          );

    if (compact) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  name,
                  const SizedBox(height: 8),
                  trailing,
                ],
              ),
            ),
            const SizedBox(width: 8),
            toggle,
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          SizedBox(width: 110, child: name),
          toggle,
          const Spacer(),
          trailing,
        ],
      ),
    );
  }

  Widget _buildTimeSelector(TimeOfDay? time, VoidCallback onTap) {
    return Material(
      color: AppColors.cream,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.border),
          ),
          child: Text(
            time?.format(context) ?? '--:--',
            style: AppText.body(14, w: FontWeight.w700),
          ),
        ),
      ),
    );
  }
}
