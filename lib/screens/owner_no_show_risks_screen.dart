import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../providers/auth_providers.dart';
import '../providers/owner_providers.dart';
import '../providers/owner_tasks_provider.dart';
import '../providers/team_providers.dart';
import '../services/app_localizations.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/desktop.dart';
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';
import 'owner_stripe_connect_screen.dart';

class OwnerNoShowRisksScreen extends ConsumerWidget {
  const OwnerNoShowRisksScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final clientsAsync = ref.watch(noShowRiskClientsProvider);
    final count = clientsAsync.valueOrNull?.length;

    final title = ScreenTitle(
      l?.tr('noshow_title') ?? 'RDV à risque',
      subtitle: count == null
          ? null
          : (l?.tr('noshow_subtitle') ?? "Aujourd'hui · {count} RDV")
              .replaceAll('{count}', '$count'),
      onBack: () => Navigator.pop(context),
    );

    if (isWideLayout(context)) return _desktop(context, ref, l, clientsAsync, count);

    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        bottom: false,
        child: MaxWidth(
          child: clientsAsync.when(
            loading: () => Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: Column(
                children: [
                  title,
                  const Expanded(
                    child: Center(child: CircularProgressIndicator(color: AppColors.green)),
                  ),
                ],
              ),
            ),
            error: (_, __) => _buildEmpty(context, l, title),
            data: (clients) => clients.isEmpty
                ? _buildEmpty(context, l, title)
                // Banners live INSIDE the scroll view (as leading items) so they
                // scroll away with the list instead of staying pinned at the top.
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                    itemCount: clients.length + 3,
                    // No gap after the deposit banner (i=1) — it carries its
                    // own bottom margin when visible; 16 after the title,
                    // 12 elsewhere.
                    separatorBuilder: (_, i) => SizedBox(height: i == 0 ? 16 : (i == 1 ? 0 : 12)),
                    itemBuilder: (context, i) {
                      if (i == 0) return title;
                      if (i == 1) return const _EnableDepositBanner();
                      if (i == 2) return _buildInfoBanner(context, l);
                      return _RiskClientCard(client: clients[i - 3]);
                    },
                  ),
          ),
        ),
      ),
    );
  }

  /// Web dashboard: DeskPage 1280, header with back + refresh, banners as
  /// on mobile, cards in a 2-column grid.
  Widget _desktop(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations? l,
    AsyncValue<List<NoShowRiskClient>> clientsAsync,
    int? count,
  ) {
    final canPop = Navigator.of(context).canPop();
    final header = DeskHeader(
      l?.tr('noshow_title') ?? 'RDV à risque',
      subtitle: count == null
          ? null
          : (l?.tr('noshow_subtitle') ?? "Aujourd'hui · {count} RDV")
              .replaceAll('{count}', '$count'),
      onBack: canPop ? () => Navigator.pop(context) : null,
      actions: [
        Tooltip(
          message: l?.tr('common_refresh') ?? 'Actualiser',
          child: RoundIconButton(
            icon: Icons.refresh_rounded,
            onTap: () => ref.invalidate(noShowRiskClientsProvider),
          ),
        ),
      ],
    );

    final empty = Padding(
      padding: const EdgeInsets.only(top: 40),
      child: EmptyState(
        icon: Icons.verified_rounded,
        title: l?.tr('noshow_empty_title') ?? 'Aucun RDV à risque',
        text: l?.tr('noshow_empty_desc') ??
            'Tous vos RDV d\'aujourd\'hui sont avec des clients fiables.',
        boxed: false,
      ),
    );

    final List<Widget> body = clientsAsync.when(
      loading: () => const [
        Padding(
          padding: EdgeInsets.only(top: 60),
          child: Center(child: CircularProgressIndicator(color: AppColors.green)),
        ),
      ],
      error: (_, _) => [empty],
      data: (clients) {
        if (clients.isEmpty) return [empty];
        return [
          const _EnableDepositBanner(),
          _buildInfoBanner(context, l),
          const SizedBox(height: 16),
          for (var i = 0; i < clients.length; i += 2) ...[
            if (i > 0) const SizedBox(height: 16),
            IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(child: _RiskClientCard(client: clients[i])),
                const SizedBox(width: 16),
                Expanded(
                  child: i + 1 < clients.length
                      ? _RiskClientCard(client: clients[i + 1])
                      : const SizedBox.shrink(),
                ),
              ]),
            ),
          ],
        ];
      },
    );

    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        bottom: false,
        child: DeskPage(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            header,
            const SizedBox(height: 16),
            ...body,
          ]),
        ),
      ),
    );
  }

  Widget _buildInfoBanner(BuildContext context, AppLocalizations? l) {
    return InfoBox(
      title: l?.tr('noshow_info_title') ?? 'Comment sécuriser ces RDV ?',
      text: l?.tr('noshow_info_desc') ??
          'Appelez le client pour confirmer, ou demandez une avance par virement bancaire pour garantir la venue.',
    );
  }

  Widget _buildEmpty(BuildContext context, AppLocalizations? l, Widget title) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
      children: [
        title,
        const SizedBox(height: 40),
        EmptyState(
          icon: Icons.verified_rounded,
          title: l?.tr('noshow_empty_title') ?? 'Aucun RDV à risque',
          text: l?.tr('noshow_empty_desc') ??
              'Tous vos RDV d\'aujourd\'hui sont avec des clients fiables.',
          boxed: false,
        ),
      ],
    );
  }
}

/// Promotes the "Risky-client deposit" feature on the at-risk screen.
/// Shows ONLY when card payments are active (Stripe chargesEnabled) AND the
/// deposit isn't configured yet (`noShowDepositRate == 0`) — so the owner
/// can fix the no-show problem at its root in one tap. Hidden otherwise.
class _EnableDepositBanner extends ConsumerWidget {
  const _EnableDepositBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Card-payment settings are owner-only: never promote them to a gérant.
    if (ref.watch(activeTeamMemberProvider) != null ||
        ref.watch(employeeSessionProvider).valueOrNull != null) {
      return const SizedBox.shrink();
    }
    final salon = ref.watch(ownerSalonProvider).valueOrNull;
    if (salon == null) return const SizedBox.shrink();
    // Already configured → nothing to promote.
    if (salon.noShowDepositRate > 0) return const SizedBox.shrink();

    // `chargesEnabled` lives under salons/{id}.stripeConnect (billing-only,
    // not on SalonModel), so read it once here.
    return Consumer(
      builder: (context, ref, _) {
        final snap = ref.watch(_salonStripeConnectProvider(salon.id));
        if (!snap.hasValue) return const SizedBox.shrink();
        final connect = snap.value;
        final chargesEnabled =
            connect is Map && connect['chargesEnabled'] == true;
        if (!chargesEnabled) return const SizedBox.shrink();

        final l = AppLocalizations.of(context);
        return Padding(
          // Bottom margin separates the CTA from the info banner below;
          // collapses to nothing when this banner is hidden (SizedBox above).
          padding: const EdgeInsets.only(bottom: 14),
          child: Material(
            color: AppColors.green,
            borderRadius: BorderRadius.circular(18),
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => const OwnerStripeConnectScreen()),
              ),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: .16),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.shield_outlined, color: Colors.white, size: 18),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l?.tr('noshow_deposit_cta_title') ??
                                'Sécurisez ces RDV automatiquement',
                            style: AppText.body(14, w: FontWeight.w700, c: Colors.white),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            l?.tr('noshow_deposit_cta_desc') ??
                                'Vos paiements par carte sont actifs. Activez l\'acompte automatique pour exiger une avance des clients à risque — sans bloquer les clients fiables.',
                            style: AppText.body(12, c: Colors.white.withValues(alpha: .85), h: 1.4),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            l?.tr('noshow_deposit_cta_button') ??
                                'Activer l\'acompte risky',
                            style: AppText.body(13, w: FontWeight.w800, c: Colors.white),
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right_rounded, color: Colors.white),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _RiskClientCard extends StatelessWidget {
  const _RiskClientCard({required this.client});
  final NoShowRiskClient client;

  String _cleanPhone(String? p) {
    if (p == null) return '';
    return p.replaceAll(RegExp(r'[^\d+]'), '');
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    // Nom vide (le provider n'a pas de contexte) → « Client » traduit.
    final name = client.clientName.isNotEmpty
        ? client.clientName
        : (l?.tr('agenda_client') ?? 'Client');
    final phone = _cleanPhone(client.clientPhone);
    final hasPhone = phone.isNotEmpty;
    // `dateTime` is wall-clock-UTC: formatted as-is, never converted.
    final time = DateFormat('HH:mm').format(client.todayAppt.dateTime);

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header: avatar + name + rate badge
          Row(
            children: [
              Avatar(client.clientName.isNotEmpty ? client.clientName : '?'),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.body(16, w: FontWeight.w700),
                    ),
                    Text(
                      '${l?.tr('noshow_today_time') ?? "Aujourd'hui"} · $time · ${client.todayAppt.serviceName}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.body(12.5, w: FontWeight.w600, c: AppColors.textMuted),
                    ),
                    if (hasPhone)
                      Text(phone, style: AppText.muted(12)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Pill('${client.rate} %', bg: AppColors.redBg, fg: AppColors.redFg, height: 26),
                  const SizedBox(height: 2),
                  Text(l?.tr('noshow_rate_label') ?? 'annul. / absences', style: AppText.muted(10.5)),
                ],
              ),
            ],
          ),
          if (client.isCrossSalon) ...[
            const SizedBox(height: 10),
            InfoBox(
              icon: Icons.travel_explore_rounded,
              bg: AppColors.blueBg,
              fg: AppColors.blueFg,
              text: l?.tr('noshow_cross_salon_hint') ??
                  'Historique cumulé sur d\'autres salons (jamais venu chez vous)',
            ),
          ],
          const SizedBox(height: 12),
          // Stats row
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.beige,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _StatItem(
                    label: client.isCrossSalon
                        ? (l?.tr('noshow_past_total_global') ?? 'RDV totaux')
                        : (l?.tr('noshow_past_total') ?? 'RDV passés'),
                    value: '${client.totalPast}',
                  ),
                ),
                Expanded(
                  child: _StatItem(
                    label: l?.tr('noshow_past_cancelled') ?? 'Annulés',
                    value: '${client.cancelledPast}',
                    color: AppColors.redFg,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          // Actions
          if (hasPhone)
            Row(
              children: [
                Expanded(
                  child: SoftButton(
                    l?.tr('noshow_call') ?? 'Appeler',
                    icon: Icons.phone_outlined,
                    iconColor: AppColors.green,
                    height: 44,
                    onTap: () async {
                      final uri = Uri.parse('tel:$phone');
                      if (await canLaunchUrl(uri)) {
                        await launchUrl(uri);
                      }
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: PrimaryButton(
                    'WhatsApp',
                    icon: Icons.chat_bubble_outline,
                    height: 44,
                    onTap: () async {
                      final msg = Uri.encodeComponent(
                          (l?.tr('noshow_wa_template') ??
                                  'Bonjour {name}, je vous confirme votre RDV chez nous aujourd\'hui à {time} pour {service}. Merci de me confirmer votre venue.')
                              .replaceAll('{name}', name.split(' ').first)
                              .replaceAll('{time}', time)
                              .replaceAll('{service}', client.todayAppt.serviceName));
                      final uri = Uri.parse(
                          'https://wa.me/${phone.replaceAll("+", "")}?text=$msg');
                      if (await canLaunchUrl(uri)) {
                        await launchUrl(uri,
                            mode: LaunchMode.externalApplication);
                      }
                    },
                  ),
                ),
              ],
            )
          else
            Container(
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: AppColors.border),
              ),
              child: Text(
                l?.tr('noshow_no_phone') ?? 'Pas de téléphone',
                style: AppText.body(14, w: FontWeight.w600, c: AppColors.textMuted),
              ),
            ),
        ],
      ),
    );
  }
}

class _StatItem extends StatelessWidget {
  const _StatItem({
    required this.label,
    required this.value,
    this.color,
  });
  final String label;
  final String value;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(value, style: AppText.body(17, w: FontWeight.w800, c: color ?? AppColors.greenDeep)),
        Text(label, style: AppText.muted(11.5)),
      ],
    );
  }
}

// `stripeConnect` lives on the salon doc but not on SalonModel. Read once
// per salon (a FutureBuilder with an inline .get() re-read it every rebuild).
final _salonStripeConnectProvider =
    FutureProvider.autoDispose.family<Object?, String>((ref, salonId) async {
  final doc =
      await FirebaseFirestore.instance.collection('salons').doc(salonId).get();
  return doc.data()?['stripeConnect'];
});
