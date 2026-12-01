import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';
import '../services/database_service.dart';
import '../services/auth_service.dart';
import '../models/notification_model.dart';
import 'subscriptions/subscriptions_page.dart';
import '../services/app_localizations.dart';

class NotificationsScreen extends StatefulWidget {
  /// Optional explicit notifications owner. When null, falls back to the
  /// signed-in Firebase uid. The member view passes the synthetic key
  /// `emp_${salonId}_${memberId}` so a member in profile-selector mode
  /// (sharing the owner's Firebase session) still sees THEIR own notifs,
  /// not the owner's.
  const NotificationsScreen({super.key, this.userId, this.onClose});

  final String? userId;

  /// Set when shown as the large-screen side panel: a close button instead
  /// of the back arrow.
  final VoidCallback? onClose;

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  final _db = DatabaseService();
  final _auth = AuthService();

  late final Stream<List<NotificationModel>>? _stream;

  @override
  void initState() {
    super.initState();
    final uid = widget.userId ?? _auth.currentUserId;
    _stream = uid == null ? null : _db.getNotifications(uid);
  }

  // Marked read when LEAVING the screen: marking on open meant the user
  // never saw which notifications were new (unread dots vanished at once).
  @override
  void dispose() {
    final uid = widget.userId ?? _auth.currentUserId;
    if (uid != null) {
      _db.markAllNotificationsRead(uid).catchError((_) {});
    }
    super.dispose();
  }

  String _formatTime(DateTime date, AppLocalizations? l) {
    final now = DateTime.now();
    final diff = now.difference(date);

    if (diff.inMinutes < 1) return l?.tr('notifications_just_now') ?? 'À l\'instant';
    if (diff.inMinutes < 60) return (l?.tr('notifications_minutes_ago') ?? 'Il y a {min}min').replaceAll('{min}', '${diff.inMinutes}');
    if (diff.inHours < 24) return (l?.tr('notifications_hours_ago') ?? 'Il y a {hours}h').replaceAll('{hours}', '${diff.inHours}');
    if (diff.inDays == 1) return l?.tr('notifications_yesterday') ?? 'Hier';
    if (diff.inDays < 7) return (l?.tr('notifications_days_ago') ?? 'Il y a {days}j').replaceAll('{days}', '${diff.inDays}');
    return '${date.day}/${date.month}/${date.year}';
  }

  /// Open the WhatsApp chat with the client behind a handover notification.
  /// Falls back to a snackbar (showing the number to copy) when no app can
  /// open the link — e.g. an emulator without WhatsApp or a browser.
  Future<void> _openClientWhatsApp(String phone) async {
    final l = AppLocalizations.of(context);
    final digits = phone.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return;
    final uri = Uri.parse('https://wa.me/$digits');
    bool launched = false;
    try {
      launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      launched = false;
    }
    if (!launched && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text((l?.tr('notif_handover_no_wa') ??
                'WhatsApp indisponible sur cet appareil. Numéro du client : {phone}')
            .replaceAll('{phone}', '+$digits')),
      ));
    }
  }

  /// Icon + tile colours per notification type (presentation only).
  (IconData, Color, Color) _styleForType(String type) {
    switch (type) {
      case 'appointment':
      case 'new_appointment':
      case 'appointment_rescheduled':
      case 'rescheduled':
      case 'reschedule_escalated':
      case 'reminder':
      case 'status_change':
      case 'assignment':
      case 'waitlist':
      case 'waitlist_available':
      case 'closure_reminder':
        return (Icons.calendar_today_outlined, AppColors.blueBg, AppColors.blueFg);
      case 'new_message':
      case 'custom_request_approved':
        return (Icons.chat_bubble_outline, AppColors.greenLight, AppColors.greenOk);
      case 'new_order':
      case 'order_status':
      case 'low_stock':
        return (Icons.shopping_bag_outlined, AppColors.goldBg, AppColors.goldFg);
      case 'payment':
        return (Icons.credit_card, AppColors.greenLight, AppColors.greenOk);
      // Stripe Connect alerts (document due, bank rejected, suspended).
      case 'card_payments':
        return (Icons.credit_card, AppColors.amberBg, AppColors.amberFg);
      case 'promotion':
      case 'new_promotion':
      case 'birthday':
        return (Icons.sell_outlined, AppColors.terraBg, AppColors.terraFg);
      case 'review_reward_pending':
      case 'review_reward_validated':
        return (Icons.star_outline_rounded, AppColors.goldBg, AppColors.goldFg);
      case 'bot_handover':
        return (Icons.auto_awesome, AppColors.greenDark, AppColors.greenMint);
      case 'subscription':
      case 'subscription_offpeak':
        return (Icons.autorenew_rounded, AppColors.greenLight, AppColors.greenOk);
      default:
        return (Icons.notifications_none_rounded, AppColors.beige, AppColors.greenDeep);
    }
  }

  /// Day-group header: Today / Yesterday / "lundi 6 octobre".
  String _dayLabel(DateTime day, AppLocalizations? l) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final diff = today.difference(day).inDays;
    if (diff == 0) return l?.tr('chat_today') ?? "Aujourd'hui";
    if (diff == 1) return l?.tr('notifications_yesterday') ?? 'Hier';
    final locale = Localizations.localeOf(context).languageCode;
    final pattern = day.year == now.year ? 'EEEE d MMMM' : 'd MMMM yyyy';
    return DateFormat(pattern, locale).format(day);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final uid = widget.userId ?? _auth.currentUserId;
    final canPop = ModalRoute.of(context)?.canPop ?? false;

    Widget body;
    if (uid == null) {
      body = EmptyState(
        icon: Icons.lock_outline_rounded,
        boxed: false,
        title: l?.tr('notifications_not_connected') ?? 'Non connecté',
      );
    } else {
      body = StreamBuilder<List<NotificationModel>>(
        stream: _stream,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 48),
              child: Center(
                child: CircularProgressIndicator(color: AppColors.green),
              ),
            );
          }
          if (snapshot.hasError) {
            return EmptyState(
              icon: Icons.error_outline_rounded,
              title: l?.tr('common_load_error') ??
                  'Impossible de charger les notifications.',
            );
          }

          final notifications = snapshot.data ?? [];

          if (notifications.isEmpty) {
            return EmptyState(
              icon: Icons.notifications_off_outlined,
              boxed: false,
              title: l?.tr('notifications_empty') ?? 'Aucune notification',
            );
          }

          // Group by calendar day (stream order — newest first — is kept).
          final groups = <DateTime, List<NotificationModel>>{};
          for (final n in notifications) {
            final d = DateTime(
                n.createdAt.year, n.createdAt.month, n.createdAt.day);
            groups.putIfAbsent(d, () => []).add(n);
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final g in groups.entries) ...[
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 8),
                  child: Text(_dayLabel(g.key, l).toUpperCase(),
                      style: AppText.label()),
                ),
                DividedList(children: [
                  for (final n in g.value) _row(n, l),
                ]),
                const SizedBox(height: 18),
              ],
            ],
          );
        },
      );
    }

    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
              AppSpace.screen, 12, AppSpace.screen, 32),
          children: [
            MaxWidth(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ScreenTitle(
                    l?.tr('notifications_title') ?? 'Notifications',
                    onBack: widget.onClose == null && canPop ? () => Navigator.pop(context) : null,
                    actions: [
                      if (widget.onClose != null)
                        RoundIconButton(
                          icon: Icons.close_rounded,
                          bg: AppColors.beige,
                          size: 40,
                          onTap: widget.onClose,
                        ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  body,
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(NotificationModel n, AppLocalizations? l) {
    final isHandover =
        n.type == 'bot_handover' && (n.clientPhone?.trim().isNotEmpty ?? false);
    final style = _styleForType(n.type);
    final unread = !n.isRead;
    return Material(
      color: unread ? const Color(0xFFFBFAF6) : Colors.transparent,
      child: InkWell(
        onTap: () {
          _db.markNotificationRead(n.id);
          // A handover means a client is waiting — tapping opens
          // the WhatsApp chat with them directly.
          if (isHandover) _openClientWhatsApp(n.clientPhone!);
          if (n.type == 'subscription' || n.type == 'subscription_offpeak') {
            Navigator.push(context, MaterialPageRoute(
              builder: (_) => SubscriptionsPage(initialTab: n.type == 'subscription' ? 1 : 0),
            ));
          }
        },
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IconTile(style.$1, bg: style.$2, fg: style.$3, size: 40, radius: 13),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            n.title,
                            style: AppText.body(14.5,
                                w: unread ? FontWeight.w800 : FontWeight.w700),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            _formatTime(n.createdAt, l),
                            style: AppText.body(11.5,
                                w: FontWeight.w600, c: AppColors.textMuted),
                          ),
                        ),
                        if (unread)
                          Container(
                            width: 8,
                            height: 8,
                            margin: const EdgeInsets.only(left: 6, top: 6),
                            decoration: const BoxDecoration(
                              color: AppColors.green,
                              shape: BoxShape.circle,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      n.body,
                      style: AppText.body(13,
                          c: AppColors.secondary600, h: 1.45),
                    ),
                    if (isHandover) ...[
                      const SizedBox(height: 8),
                      PrimaryButton(
                        '${l?.tr('notif_handover_reply') ?? 'Répondre sur WhatsApp'}'
                        '${(n.clientName?.trim().isNotEmpty ?? false) ? ' · ${n.clientName}' : ''}'
                        ' · ${n.clientPhone}',
                        icon: Icons.chat_bubble_outline,
                        color: AppColors.whatsapp,
                        height: 40,
                        expand: false,
                        onTap: () {
                          _db.markNotificationRead(n.id);
                          _openClientWhatsApp(n.clientPhone!);
                        },
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
