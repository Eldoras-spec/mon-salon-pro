import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/owner_providers.dart';
import '../providers/team_providers.dart';
import '../services/app_localizations.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/desktop.dart';
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';
import 'member_home_screen.dart';

class GerantCongesScreen extends ConsumerWidget {
  const GerantCongesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final member = ref.watch(activeTeamMemberProvider);
    final salonAsync = ref.watch(ownerSalonProvider);

    if (member == null) return const SizedBox.shrink();

    final tablet = isTablet(context);
    final hPad = tablet ? 24.0 : AppSpace.screen;

    Widget content({EdgeInsetsGeometry? padding}) => salonAsync.when(
          loading: () => const Center(
            child: CircularProgressIndicator(color: AppColors.green),
          ),
          error: (e, _) => Center(
            child: Text(
              (l?.tr('gerant_conges_error') ?? 'Erreur: {error}')
                  .replaceAll('{error}', '$e'),
              style: AppText.muted(14),
            ),
          ),
          data: (salon) {
            if (salon == null) {
              return Center(
                child: Text(
                  l?.tr('member_salon_not_found') ?? 'Salon introuvable',
                  style: AppText.muted(14),
                ),
              );
            }
            return UnavailabilityTab(
                salonId: salon.id, member: member, padding: padding);
          },
        );

    // ── Web dashboard (window >= 1100): header + 2-column content ──
    if (isWideLayout(context)) {
      return Scaffold(
        backgroundColor: AppColors.cream,
        body: DeskPage(
          scroll: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DeskHeader(
                l?.tr('unavailability_title') ?? 'Mes Indisponibilités',
                subtitle: l?.tr('unavailability_subtitle') ??
                    'Vos jours et créneaux indisponibles',
              ),
              const SizedBox(height: 12),
              Expanded(
                child: content(
                    padding: const EdgeInsets.only(top: 4, bottom: 24)),
              ),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(hPad, tablet ? 20 : 12, hPad, 4),
              child: ScreenTitle(
                l?.tr('unavailability_title') ?? 'Mes Indisponibilités',
                subtitle: l?.tr('unavailability_subtitle') ??
                    'Vos jours et créneaux indisponibles',
              ),
            ),
            Expanded(child: content()),
          ],
        ),
      ),
    );
  }
}
