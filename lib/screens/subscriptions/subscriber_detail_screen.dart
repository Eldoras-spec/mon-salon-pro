import 'package:flutter/material.dart';

import '../../l10n/sub_ai_strings.dart';
import '../../models/subscription_models.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';
import 'sub_page.dart';
import '../../widgets/ds/responsive.dart';
import '../../widgets/ds/ui.dart';
import 'subscriptions_screen.dart' show subscriberNextLabel, subscriberStatusTone;

/// Fiche abonnée : formule, utilisation du mois, séances, paiements, actions.
/// « Résilier maintenant » passe par une confirmation avant d'appeler [onCancelNow].
class SubscriberDetailScreen extends StatelessWidget {
  const SubscriberDetailScreen({
    super.key,
    required this.subscriber,
    required this.formatMoney,
    required this.formatDate,
    this.formatDateTime,
    this.onBack,
    this.onWhatsApp,
    this.onCall,
    this.onGiftSession,
    this.onCancelAtPeriodEnd,
    this.onCancelNow,
    this.onOpenSession,
  });

  final Subscriber subscriber;
  final MoneyFormatter formatMoney;
  final DateFormatter formatDate;

  /// Date + heure d'une séance (« Mer. 7 oct. · 11:00 »). Repli : [formatDate].
  final DateFormatter? formatDateTime;
  final VoidCallback? onBack, onWhatsApp, onCall, onGiftSession, onCancelAtPeriodEnd, onCancelNow;
  final ValueChanged<SubscriberSession>? onOpenSession;

  @override
  Widget build(BuildContext context) {
    final s = subscriber;
    final tablet = isTablet(context);
    String t(String k, [Map<String, Object> p = const {}]) => trS(context, k, p);
    final tone = subscriberStatusTone(s.status);
    final ended = s.status == SubscriberStatus.cancelled;
    final ratio = s.sessionsIncluded == null || s.sessionsIncluded == 0 ? null : s.sessionsUsed / s.sessionsIncluded!;

    Widget card(String titleKey, List<Widget> children) => AppCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Text(t(titleKey).toUpperCase(), style: AppText.label()), const SizedBox(height: 8), ...children]),
        );
    List<Widget> divided(List<Widget> rows) => [
          for (var i = 0; i < rows.length; i++) ...[if (i > 0) const Divider(height: 1, thickness: 1, color: AppColors.divider), rows[i]]
        ];

    final header = AppCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Avatar(s.clientName, size: 52, serif: true),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s.clientName, style: AppText.title(22)),
              if (s.phone.isNotEmpty) ...[const SizedBox(height: 4), Text(s.phone, textDirection: TextDirection.ltr, style: AppText.muted(13))],
            ]),
          ),
          const SizedBox(width: 8),
          Pill(t('sub.sstatus.${s.status.name}'), bg: tone.$1, fg: tone.$2, dot: true, height: 26),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(child: PrimaryButton(t('sub.whatsapp'), icon: Icons.chat_bubble_outline, color: AppColors.whatsapp, height: 46, onTap: onWhatsApp)),
          const SizedBox(width: 8),
          Expanded(child: SoftButton(t('sub.call'), icon: Icons.phone_outlined, height: 46, onTap: onCall)),
        ]),
      ]),
    );

    final plan = card('sub.fiche.plan', divided([
      KvRow(t('sub.fiche.plan'), s.planName),
      KvRow(t('sub.fiche.price'), '${formatMoney(s.monthlyPrice, s.currency)} ${t('sub.perMonth')}'),
      KvRow(t('sub.fiche.start'), formatDate(s.startDate)),
      if (s.endDate != null) KvRow(t('sub.fiche.end'), formatDate(s.endDate!)),
    ]));

    final usage = card('sub.fiche.usage', [
      Text.rich(TextSpan(children: [
        TextSpan(text: s.sessionsIncluded == null ? '${s.sessionsUsed}' : '${s.sessionsUsed} / ${s.sessionsIncluded}', style: AppText.display(28)),
        TextSpan(text: '  ${t('sub.fiche.used')}', style: AppText.body(13, w: FontWeight.w600, c: AppColors.textMuted)),
      ])),
      if (ratio != null) ...[const SizedBox(height: 10), ProgressBar(ratio, height: 10)],
      const SizedBox(height: 10),
      Text(subscriberNextLabel(context, s, formatDate), style: AppText.muted(12.5)),
      if (!ended) ...[
        const SizedBox(height: 10),
        SoftButton(t('sub.gift'), icon: Icons.card_giftcard_outlined, bg: AppColors.greenLight, fg: AppColors.greenDark, iconColor: AppColors.greenOk, height: 46, onTap: onGiftSession),
      ],
    ]);

    final sessions = card(
      'sub.fiche.sessions',
      s.sessions.isEmpty
          ? [Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Text(t('sub.fiche.noSessions'), style: AppText.muted(13)))]
          : divided([
              for (final x in s.sessions)
                ListRow(
                  title: x.serviceName,
                  subtitle: [(formatDateTime ?? formatDate)(x.date), if (x.employeeName != null) x.employeeName!].join(' · '),
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  minHeight: 52,
                  onTap: onOpenSession == null ? null : () => onOpenSession!(x),
                  trailing: x.done ? Pill(t('sub.session.done'), bg: AppColors.greenLight, fg: AppColors.greenOk) : Pill(t('sub.session.upcoming'), bg: AppColors.blueBg, fg: AppColors.blueFg),
                ),
            ]),
    );

    final payments = card(
      'sub.fiche.payments',
      s.payments.isEmpty
          ? [Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Text(t('sub.fiche.noPayments'), style: AppText.muted(13)))]
          : divided([
              for (final x in s.payments)
                ListRow(
                  title: formatMoney(x.amount, s.currency),
                  subtitle: formatDate(x.date),
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  minHeight: 52,
                  trailing: x.status == SubscriptionPaymentStatus.paid ? Pill(t('sub.pay.paid'), bg: AppColors.greenLight, fg: AppColors.greenOk) : Pill(t('sub.pay.failed'), bg: AppColors.redBg, fg: AppColors.redFg),
                ),
            ]),
    );

    final actions = ended
        ? const SizedBox.shrink()
        : Row(children: [
            if (s.status != SubscriberStatus.cancelScheduled) ...[
              Expanded(child: SoftButton(t('sub.cancelAtEnd'), bg: AppColors.white, height: 50, onTap: onCancelAtPeriodEnd)),
              const SizedBox(width: 10),
            ],
            Expanded(child: DangerButton(t('sub.cancelNow'), height: 50, onTap: () => _confirmCancel(context))),
          ]);

    return SubPage(
      navKey: 'abonnements',
      child: MaxWidth(
        width: tablet ? 900 : 720,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          ScreenTitle(t('sub.fiche.title'), onBack: onBack),
          const SizedBox(height: 16),
          header,
          const SizedBox(height: 12),
          ResponsiveGrid(gap: 12, children: [plan, usage, sessions, payments]),
          actions,
        ]),
      ),
    );
  }

  Future<void> _confirmCancel(BuildContext context) async {
    final ok = await showConfirm(
      context,
      icon: Icons.warning_amber_rounded,
      title: trS(context, 'sub.cancelNow.title'),
      text: trS(context, 'sub.cancelNow.text', {'plan': subscriber.planName, 'name': subscriber.clientName}),
      confirm: trS(context, 'sub.cancelNow'),
      cancel: trS(context, 'sub.cancel'),
    );
    if (ok) onCancelNow?.call();
  }
}
