import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:flutter/material.dart';

import '../models/team_member_model.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ui.dart';
import 'owner_onboarding_step1_screen.dart'
    show OnboardingStepScaffold, OnboardingPrimaryButton;
import '../services/database_service.dart';
import '../services/fb_events_service.dart';
import '../services/onboarding_progress.dart';
import '../services/plan_config.dart';
import '../models/salon_model.dart';
import 'registration_success_screen.dart';
import 'claim_onboarding_screen.dart';
import 'owner_set_location_screen.dart';
import '../services/claim_intent.dart';
import '../services/app_localizations.dart';
import '../widgets/service_form_dialog.dart';
import '../utils/currency_helper.dart';

class ServiceEntry {
  String name;
  String category;
  String description;
  double price;
  int durationMins;
  Set<String> assignedMemberNames;
  bool isComplex;
  List<Map<String, dynamic>> options;

  ServiceEntry({
    required this.name,
    required this.category,
    this.description = '',
    required this.price,
    required this.durationMins,
    Set<String>? assignedMemberNames,
    this.isComplex = false,
    List<Map<String, dynamic>>? options,
  }) : assignedMemberNames = assignedMemberNames ?? {},
       options = options ?? [];
}

class OwnerOnboardingStep4Screen extends StatefulWidget {
  final Map<String, dynamic> salonData;
  final List<TeamMemberModel> teamMembers;
  const OwnerOnboardingStep4Screen({
    super.key,
    required this.salonData,
    this.teamMembers = const [],
  });

  @override
  State<OwnerOnboardingStep4Screen> createState() =>
      _OwnerOnboardingStep4ScreenState();
}

class _OwnerOnboardingStep4ScreenState
    extends State<OwnerOnboardingStep4Screen> {
  bool _isLoading = false;
  final _databaseService = DatabaseService();
  final List<ServiceEntry> _services = [];

  @override
  void initState() {
    super.initState();
    // « C'est mon salon » : prestations déjà choisies dans la checklist,
    // assignées par défaut à toute l'équipe (modifiables ici).
    final pre = widget.salonData['services'];
    if (pre is List && pre.isNotEmpty) {
      final team = widget.teamMembers.map((m) => m.name).toSet();
      for (final raw in pre) {
        if (raw is! Map) continue;
        _services.add(ServiceEntry(
          name: (raw['name'] ?? '').toString(),
          category: (raw['category'] ?? 'Beauté').toString(),
          price: (raw['price'] as num?)?.toDouble() ?? 0,
          durationMins: (raw['duration'] as num?)?.toInt() ?? 60,
          assignedMemberNames: {...team},
        ));
      }
    }
  }

  // ── Finish setup ─────────────────────────────────────────────────────────────

  Future<void> _finishSetup() async {
    if (_services.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppLocalizations.of(context)
                  ?.tr('onb_services_required') ??
              'Veuillez ajouter au moins un service'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    for (final s in _services) {
      if (s.assignedMemberNames.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text((AppLocalizations.of(context)
                        ?.tr('onb_service_unassigned') ??
                    'Le service "{name}" doit être assigné à au moins un employé')
                .replaceAll('{name}', s.name)),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }
    }

    setState(() => _isLoading = true);

    try {
      final selectedServices = _services
          .map(
            (s) => {
              'name': s.name,
              'category': s.category,
              'description': s.description,
              'price': s.price,
              'duration': s.durationMins,
              'isComplex': s.isComplex,
              if (s.isComplex && s.options.isNotEmpty) 'options': s.options,
            },
          )
          .toList();

      final Map<String, dynamic> finalSalonData =
          Map<String, dynamic>.from(widget.salonData);
      finalSalonData['services'] = selectedServices;
      finalSalonData['createdAt'] = DateTime.now();

      final salonId = finalSalonData['ownerId'] as String;

      final salon = SalonModel(
        id: salonId,
        ownerId: salonId,
        name: finalSalonData['name'],
        address: finalSalonData['address'],
        city: finalSalonData['city'],
        country: finalSalonData['country'] ?? 'Maroc',
        description: finalSalonData['description'],
        category: finalSalonData['category'],
        rating: 0.0,
        reviewCount: 0,
        images: List<String>.from(finalSalonData['images'] ?? []),
        logoUrl: finalSalonData['logoUrl'],
        workingHours: Map<String, dynamic>.from(
          finalSalonData['workingHours'] ?? {},
        ),
        services: List<Map<String, dynamic>>.from(
          finalSalonData['services'] ?? [],
        ),
        serviceCategories: List<String>.from(
          _services.map((s) => s.category).toSet().toList(),
        ),
        latitude: finalSalonData['latitude'] as double?,
        longitude: finalSalonData['longitude'] as double?,
        createdAt: DateTime.now(),
        socialLinks: finalSalonData['socialLinks'] != null
            ? Map<String, String>.from(finalSalonData['socialLinks'])
            : {},
        currency: finalSalonData['currency'] as String? ?? 'MAD',
        salonType: finalSalonData['salonType'] as String? ?? 'femme',
        // Always create the salon as Free at signup, even if the owner
        // selected Essentiel / Business at the plan screen. The actual
        // upgrade happens via Apple / Play Billing right after — the RC
        // webhook (`onRevenueCatEvent`) flips `salon.plan` once Apple
        // confirms. Creating the doc first guarantees the webhook has
        // something to update and avoids the race condition where the
        // webhook fires before the doc exists.
        plan: PlanConfig.planFree,
        timezone: (finalSalonData['timezone'] as String?)?.trim().isNotEmpty ==
                true
            ? finalSalonData['timezone'] as String
            : 'Africa/Casablanca',
      );

      // Team assignments FIRST, salon doc LAST: the salon doc is what flips
      // the router to the dashboard. Written the other way round, a kill in
      // between left a live salon whose members had no assigned services.
      for (final member in widget.teamMembers) {
        if (member.id.isEmpty) continue;
        final assignedServices = _services
            .where((s) => s.assignedMemberNames.contains(member.name))
            .map((s) => s.name)
            .toList();
        await _databaseService.updateTeamMember(
          salonId,
          member.id,
          {'assignedServiceNames': assignedServices},
        );
      }


      await _databaseService.saveSalon(salon);
      // Salon created → onboarding done. Clear the saved draft so the funnel
      // signal and resume state don't linger.
      await OnboardingProgress.clear();

      // FB conversion: fire ONLY here (salon actually created = onboarding
      // finalized), so app-install campaigns optimize on real owners, not on
      // Firebase signups that abandon at step 1. Fire-and-forget.
      unawaited(FbEventsService.logSalonCreated());
      if (mounted) {
        final claimed = widget.salonData['claimedListingId'] != null;
        if (claimed) await ClaimIntent.clear();
        if (!mounted) return;
        // « Ajouter mon salon » par le site : position obligatoire (épingle
        // sur la carte ou GPS du navigateur) avant de terminer.
        if (kIsWeb && !claimed) {
          var placed = false;
          while (!placed && mounted) {
            placed = await Navigator.push<bool>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => OwnerSetLocationScreen(salon: salon),
                  ),
                ) ==
                true;
          }
          if (!mounted) return;
        }
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => claimed
                ? ClaimDoneScreen(salonData: finalSalonData)
                : const RegistrationSuccessScreen(isOwner: true),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text((AppLocalizations.of(context)
                          ?.tr('onb_save_error') ??
                      'Erreur lors de la sauvegarde : {error}')
                  .replaceAll('{error}', '$e'))),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // ── Show service dialog ───────────────────────────────────────────────────

  void _showServiceModal({ServiceEntry? existing, int? index}) {
    // Convert ServiceEntry to Map for the shared dialog
    Map<String, dynamic>? existingMap;
    Set<String> assignedMembers = {};
    if (existing != null) {
      existingMap = {
        'name': existing.name,
        'category': existing.category,
        'description': existing.description,
        'price': existing.price,
        'duration': existing.durationMins,
        'isComplex': existing.isComplex,
        if (existing.options.isNotEmpty) 'options': existing.options,
      };
      assignedMembers = existing.assignedMemberNames;
    }

    // Full screen on phone, centered dialog (max 600 px) on tablet.
    ServiceFormDialog.open(
      context,
      ServiceFormDialog(
          existing: existingMap,
          assignedMembers: assignedMembers,
          teamMembers: widget.teamMembers,
          salonId: widget.salonData['ownerId'] as String? ?? '',
          salonType: (widget.salonData['salonType'] as String?) ?? 'femme',
          isPremium: false,
          galleryStorageUsed: 0,
          currency: widget.salonData['currency'] as String? ?? 'MAD',
          onSave: (map) {
            final entry = ServiceEntry(
              name: map['name'] as String,
              category: map['category'] as String,
              description: map['description'] as String? ?? '',
              price: (map['price'] as num?)?.toDouble() ?? 0.0,
              durationMins: map['duration'] as int? ?? 30,
              assignedMemberNames: Set<String>.from(map['assignedMembers'] ?? []),
              isComplex: map['isComplex'] == true,
              options: map['options'] != null
                  ? List<Map<String, dynamic>>.from(map['options'] as List)
                  : [],
            );
            setState(() {
              if (index != null) {
                _services[index] = entry;
              } else {
                _services.add(entry);
              }
            });
          },
        ),
    );
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return OnboardingStepScaffold(
      step: 6,
      stepLabel: l?.tr('onboarding_step4_step') ?? 'Étape 6 sur 6',
      title: l?.tr('onboarding_step4_title') ?? 'Vos Services',
      subtitle: l?.tr('onboarding_step4_subtitle') ??
          'Créez vos services et assignez-les à vos employés.',
      children: [
        // Services list
        if (_services.isEmpty)
          EmptyState(
            icon: Icons.content_cut,
            title: l?.tr('onboarding_step4_empty_title') ??
                'Aucun service ajouté',
            text: l?.tr('onboarding_step4_empty_subtitle') ??
                'Ajoutez au moins un service pour votre salon',
          )
        else
          DividedList(
            children: [
              for (var i = 0; i < _services.length; i++)
                _buildServiceRow(i, _services[i]),
            ],
          ),

        // Add service button
        OutlineButton(
          l?.tr('onboarding_step4_add') ?? 'Ajouter un service',
          icon: Icons.add_rounded,
          onTap: () => _showServiceModal(),
        ),

        // Finish
        OnboardingPrimaryButton(
          l?.tr('onboarding_step4_finish') ?? 'Terminer la configuration',
          icon: Icons.check_rounded,
          loading: _isLoading,
          onTap: _finishSetup,
        ),
      ],
    );
  }

  Widget _buildServiceRow(int index, ServiceEntry service) {
    final l = AppLocalizations.of(context);
    final currency = widget.salonData['currency'] as String? ?? 'MAD';
    return InkWell(
      onTap: () => _showServiceModal(existing: service, index: index),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const IconTile(Icons.content_cut,
                    bg: AppColors.goldBg,
                    fg: AppColors.goldFg,
                    size: 40,
                    radius: 13),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        service.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.body(15, w: FontWeight.w700),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${service.category} · ${service.durationMins} min',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.muted(12.5),
                      ),
                    ],
                  ),
                ),
                if (service.price > 0) ...[
                  const SizedBox(width: 8),
                  Text(
                    CurrencyHelper.format(service.price, currency),
                    style: AppText.display(17),
                  ),
                ],
                IconButton(
                  tooltip: l?.tr('common_delete') ?? 'Supprimer',
                  onPressed: () => setState(() => _services.removeAt(index)),
                  icon: const Icon(Icons.close_rounded,
                      size: 18, color: AppColors.textMuted),
                ),
              ],
            ),
            if (service.description.isNotEmpty) ...[
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 52, end: 6),
                child: Text(
                  service.description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.body(13, c: AppColors.textMuted, h: 1.4),
                ),
              ),
            ],
            if (service.assignedMemberNames.isNotEmpty) ...[
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 52, end: 6),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final name in service.assignedMemberNames)
                      Pill(
                        name,
                        icon: Icons.person_outline_rounded,
                        bg: AppColors.greenSoft,
                        fg: AppColors.greenOk,
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
