import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/desktop.dart';
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';
import '../models/message_model.dart';
import '../models/salon_model.dart';
import '../models/team_member_model.dart';
import '../providers/messaging_providers.dart';
import '../services/database_service.dart';
import '../services/message_service.dart';
import '../services/notification_service.dart';
import '../services/app_localizations.dart';
import '../utils/currency_helper.dart';
import '../widgets/member_avatar.dart';

class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({
    super.key,
    required this.conversationId,
    required this.currentUserId,
    required this.isClient,
    required this.otherPartyName,
    this.showBack = true,
  });

  /// False when embedded as the detail pane of the tablet master-detail
  /// (ConversationsScreen) — no back button in the header then.
  final bool showBack;

  /// The deterministic conversation doc ID.
  final String conversationId;

  /// UID of the currently logged-in user.
  final String currentUserId;

  /// True if the current user is a client, false if owner.
  final bool isClient;

  /// Display name shown in the app-bar (salon name for client, client name for owner).
  final String otherPartyName;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen>
    with WidgetsBindingObserver {
  final _svc = MessageService();
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  bool _sending = false;
  SalonModel? _salon;

  /// Web dashboard composer: Enter sends, Shift+Enter inserts a new line.
  late final FocusNode _inputFocus = FocusNode(onKeyEvent: _onInputKey);

  KeyEventResult _onInputKey(FocusNode node, KeyEvent event) {
    if (!isWideLayout(context)) return KeyEventResult.ignored;
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key != LogicalKeyboardKey.enter &&
        key != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }
    if (HardwareKeyboard.instance.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    // Let an IME finish composing (Enter validates the composition).
    if (_controller.value.composing.isValid &&
        !_controller.value.composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    _send();
    return KeyEventResult.handled;
  }

  /// Paginated history loaded above the live 50 newest. Cleared on dispose.
  final List<MessageModel> _olderMessages = [];
  bool _loadingOlder = false;
  bool _hasMoreHistory = true;

  /// Heartbeat that refreshes `users/{uid}.activeConversationLastSeen`
  /// every 30s while the user is on this chat. The `onNewMessage` CF
  /// uses the freshness check to skip the FCM `notification` payload
  /// (silencing the iOS auto-banner) when the recipient is currently
  /// viewing the matching chat.
  Timer? _activeChatHeartbeat;

  // ── Owner quick-reply templates ──────────────────────────────────────
  List<Map<String, String>> _getQuickReplies(AppLocalizations? l) => [
    {'label': l?.tr('chat_quick_rdv_confirmed') ?? 'RDV confirmé', 'text': l?.tr('chat_quick_rdv_confirmed_text') ?? 'Votre rendez-vous est bien confirmé. À bientôt !'},
    {'label': l?.tr('chat_quick_rdv_reminder') ?? 'Rappel RDV', 'text': l?.tr('chat_quick_rdv_reminder_text') ?? 'N\'oubliez pas votre rendez-vous prévu prochainement.'},
    {'label': l?.tr('chat_quick_salon_closed') ?? 'Salon fermé', 'text': l?.tr('chat_quick_salon_closed_text') ?? 'Notre salon est actuellement fermé. Nous serons ravis de vous accueillir à la réouverture.'},
    {'label': l?.tr('chat_quick_thanks') ?? 'Merci', 'text': l?.tr('chat_quick_thanks_text') ?? 'Merci beaucoup ! N\'hésitez pas si vous avez d\'autres questions.'},
    {'label': l?.tr('chat_quick_cancellation') ?? 'Annulation', 'text': l?.tr('chat_quick_cancellation_text') ?? 'Votre rendez-vous a été annulé. N\'hésitez pas à reprendre rendez-vous quand vous le souhaitez.'},
  ];

  @override
  void initState() {
    super.initState();
    // Silence foreground push banners for the conversation being viewed.
    NotificationService.activeConversationId = widget.conversationId;
    WidgetsBinding.instance.addObserver(this);
    _scrollController.addListener(_onScroll);
    _markActiveChat();
    if (widget.isClient) {
      _svc.markReadByClient(widget.conversationId);
      _loadSalon();
    } else {
      _svc.markReadByOwner(widget.conversationId);
    }
  }

  /// Trigger "load older" when user scrolls near the top of the message list.
  void _onScroll() {
    if (!_scrollController.hasClients) return;
    if (_scrollController.position.pixels <= 100 &&
        !_loadingOlder &&
        _hasMoreHistory) {
      _loadOlderMessages();
    }
  }

  /// Fetch the next 50 messages older than the oldest currently displayed.
  /// Preserves visual scroll position so the user stays where they were reading.
  Future<void> _loadOlderMessages() async {
    if (_loadingOlder || !_hasMoreHistory) return;

    final liveMessages =
        ref.read(messagesProvider(widget.conversationId)).valueOrNull ?? [];
    final combined = [..._olderMessages, ...liveMessages];
    if (combined.isEmpty) return;

    final oldestCursor = combined.first.sentAt;
    setState(() => _loadingOlder = true);

    final oldMaxExtent = _scrollController.position.maxScrollExtent;

    try {
      final older =
          await _svc.getOlderMessages(widget.conversationId, oldestCursor);
      if (!mounted) return;

      if (older.isEmpty) {
        setState(() {
          _loadingOlder = false;
          _hasMoreHistory = false;
        });
        return;
      }

      setState(() {
        _olderMessages.insertAll(0, older);
        _loadingOlder = false;
      });

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_scrollController.hasClients) return;
        final newMaxExtent = _scrollController.position.maxScrollExtent;
        final delta = newMaxExtent - oldMaxExtent;
        _scrollController.jumpTo(_scrollController.position.pixels + delta);
      });
    } catch (_) {
      if (mounted) setState(() => _loadingOlder = false);
    }
  }

  void _markActiveChat() {
    _writeActiveChat();
    _activeChatHeartbeat?.cancel();
    _activeChatHeartbeat = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _writeActiveChat(),
    );
  }

  Future<void> _writeActiveChat() async {
    try {
      await FirebaseFirestore.instance
          .collection('users')
          .doc(widget.currentUserId)
          .update({
        'activeConversationId': widget.conversationId,
        'activeConversationLastSeen': FieldValue.serverTimestamp(),
      });
    } catch (_) {
      // best-effort; user logged out or doc gone — ignore
    }
  }

  void _clearActiveChat() {
    _activeChatHeartbeat?.cancel();
    _activeChatHeartbeat = null;
    FirebaseFirestore.instance
        .collection('users')
        .doc(widget.currentUserId)
        .update({
      'activeConversationId': FieldValue.delete(),
      'activeConversationLastSeen': FieldValue.delete(),
    }).catchError((_) {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _markActiveChat();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      _clearActiveChat();
    }
  }

  /// Load salon data for working-hours check (client side only).
  Future<void> _loadSalon() async {
    final salonId = _salonIdFromConv(widget.conversationId);
    final salon = await DatabaseService().getSalon(salonId);
    if (mounted && salon != null) {
      setState(() => _salon = salon);
    }
  }

  String _salonIdFromConv(String convId) {
    final parts = convId.split('_');
    return parts.length > 1 ? parts.sublist(1).join('_') : convId;
  }

  /// Check if the salon is currently open based on workingHours.
  bool _isSalonOpen() {
    if (_salon == null) return true; // assume open if unknown
    final now = DateTime.now();
    const dayKeys = ['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'];
    final dayKey = dayKeys[now.weekday - 1];
    final dayData = _salon!.workingHours[dayKey];
    if (dayData == null) return false;
    if (dayData is Map) {
      if (dayData['isClosed'] == true) return false;
      final open = dayData['open'] as String?;
      final close = dayData['close'] as String?;
      if (open == null || close == null) return false;
      final openParts = open.split(':');
      final closeParts = close.split(':');
      final openMinutes = int.parse(openParts[0]) * 60 + int.parse(openParts[1]);
      final closeMinutes = int.parse(closeParts[0]) * 60 + int.parse(closeParts[1]);
      final nowMinutes = now.hour * 60 + now.minute;
      return nowMinutes >= openMinutes && nowMinutes <= closeMinutes;
    }
    return true;
  }

  void _markRead() {
    if (widget.isClient) {
      _svc.markReadByClient(widget.conversationId);
    } else {
      _svc.markReadByOwner(widget.conversationId);
    }
  }

  @override
  void dispose() {
    _markRead();
    WidgetsBinding.instance.removeObserver(this);
    _clearActiveChat();
    if (NotificationService.activeConversationId == widget.conversationId) {
      NotificationService.activeConversationId = null;
    }
    _scrollController.removeListener(_onScroll);
    _controller.dispose();
    _inputFocus.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _send({String? overrideText}) async {
    final text = (overrideText ?? _controller.text).trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    if (overrideText == null) _controller.clear();
    try {
      await _svc.sendMessage(
        convId: widget.conversationId,
        senderId: widget.currentUserId,
        text: text,
        senderIsClient: widget.isClient,
      );

      // If client sends outside working hours → auto-reply
      if (widget.isClient && !_isSalonOpen()) {
        final salonId = _salonIdFromConv(widget.conversationId);
        await _svc.sendOutsideHoursReply(
          convId: widget.conversationId,
          salonId: salonId,
        );
      }

      _scrollToBottom();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text((AppLocalizations.of(context)?.tr('common_error') ?? 'Erreur : {error}').replaceAll('{error}', '$e')),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    // Messages arriving while the chat is open must not stay "unread":
    // the counter was only reset in initState, so the badge kept
    // counting them after leaving.
    ref.listen(messagesProvider(widget.conversationId), (prev, next) {
      final before = prev?.value?.length ?? 0;
      final after = next.value?.length ?? 0;
      if (after > before) _markRead();
    });
    final l = AppLocalizations.of(context);
    final tablet = isTablet(context);
    // Web dashboard: white header / composer bars around the cream thread.
    final wide = isWideLayout(context);
    final name = widget.otherPartyName;
    return Scaffold(
      backgroundColor: AppColors.cream,
      body: Column(
        children: [
          // ── Header ──
          Container(
            constraints:
                wide ? const BoxConstraints(minHeight: 68) : null,
            alignment: wide ? AlignmentDirectional.centerStart : null,
            decoration: BoxDecoration(
              color: wide ? Colors.white : AppColors.cream,
              border: Border(
                  bottom: BorderSide(
                      color: wide ? AppColors.divider : AppColors.border)),
            ),
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: wide
                    ? const EdgeInsets.symmetric(horizontal: 20, vertical: 12)
                    : const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Row(
                  children: [
                    if (widget.showBack) ...[
                      RoundIconButton(
                        icon: Icons.chevron_left_rounded,
                        onTap: () => Navigator.pop(context),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Avatar(
                      name.isNotEmpty ? name : '?',
                      size: 40,
                      serif: true,
                      initials: name.isNotEmpty ? name[0].toUpperCase() : '?',
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.body(16, w: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // ── Messages list ──
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final maxBubble =
                    constraints.maxWidth * (tablet ? 0.62 : 0.78);
                final liveAsync =
                    ref.watch(messagesProvider(widget.conversationId));

                return liveAsync.when(
                  loading: () => const Center(
                    child: CircularProgressIndicator(color: AppColors.green),
                  ),
                  error: (e, _) => Center(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        l?.tr('common_error_retry') ??
                            'Une erreur est survenue. Réessayez.',
                        textAlign: TextAlign.center,
                        style: AppText.muted(14),
                      ),
                    ),
                  ),
                  data: (liveMessages) {
                    final messages = [..._olderMessages, ...liveMessages];

                    if (messages.isEmpty) {
                      return EmptyState(
                        icon: Icons.chat_bubble_outline_rounded,
                        boxed: false,
                        title: l?.tr('chat_start_conversation') ??
                            'Démarrez la conversation',
                        text: l?.tr('chat_start_hint') ??
                            'Envoyez un message pour commencer.',
                      );
                    }

                    // Auto-scroll to bottom only when user is already near
                    // the bottom (not when scrolled up reading history).
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (!_scrollController.hasClients) return;
                      final pos = _scrollController.position;
                      final atBottom =
                          pos.maxScrollExtent - pos.pixels < 120;
                      if (atBottom) {
                        _scrollController.animateTo(
                          pos.maxScrollExtent,
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeOut,
                        );
                      }
                    });

                    return ListView.builder(
                      controller: _scrollController,
                      padding: wide
                          ? const EdgeInsets.fromLTRB(24, 20, 24, 12)
                          : const EdgeInsets.fromLTRB(16, 14, 16, 8),
                      itemCount: messages.length + (_loadingOlder ? 1 : 0),
                      itemBuilder: (context, i) {
                        if (_loadingOlder && i == 0) {
                          return const Padding(
                            padding: EdgeInsets.symmetric(vertical: 12),
                            child: Center(
                              child: SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: AppColors.green),
                              ),
                            ),
                          );
                        }
                        final idx = _loadingOlder ? i - 1 : i;
                        final msg = messages[idx];
                        final isMine = msg.senderId == widget.currentUserId;
                        final showDate = idx == 0 ||
                            !_sameDay(messages[idx - 1].sentAt, msg.sentAt);

                        return Column(
                          children: [
                            if (showDate) _DateDivider(date: msg.sentAt),
                            _MessageBubble(
                              message: msg,
                              isMine: isMine,
                              conversationId: widget.conversationId,
                              isClient: widget.isClient,
                              currencyCode: _salon?.currency ?? 'MAD',
                              maxWidth: maxBubble,
                            ),
                          ],
                        );
                      },
                    );
                  },
                );
              },
            ),
          ),

          // ── Composer: quick replies (owner) + input ──
          Container(
            padding: EdgeInsets.only(
              top: 10,
              bottom: MediaQuery.of(context).padding.bottom + 12,
            ),
            decoration: BoxDecoration(
              color: wide ? Colors.white : AppColors.cream,
              border: Border(
                  top: BorderSide(
                      color: wide ? AppColors.divider : AppColors.border)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!widget.isClient) ...[
                  _QuickReplyBar(
                    replies: _getQuickReplies(l),
                    onTap: (text) => _send(overrideText: text),
                    wrap: wide,
                  ),
                  const SizedBox(height: 10),
                ],
                _InputBar(
                  controller: _controller,
                  sending: _sending,
                  onSend: _send,
                  hintText: l?.tr('chat_input_hint') ?? 'Écrivez un message…',
                  focusNode: wide ? _inputFocus : null,
                  wide: wide,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
}

// ── Date divider ──────────────────────────────────────────────────────────────

class _DateDivider extends StatelessWidget {
  const _DateDivider({required this.date});
  final DateTime date;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(date.year, date.month, date.day);
    final diff = today.difference(day).inDays;
    final label = diff == 0
        ? (l?.tr('chat_today') ?? "Aujourd'hui")
        : diff == 1
            ? (l?.tr('notifications_yesterday') ?? 'Hier')
            : DateFormat('d MMMM yyyy',
                    Localizations.localeOf(context).languageCode)
                .format(date);

    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 10),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: AppColors.beigeDark,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          label,
          style: AppText.body(11.5,
              w: FontWeight.w700, c: AppColors.secondary600),
        ),
      ),
    );
  }
}

// ── Message bubble ────────────────────────────────────────────────────────────

class _MessageBubble extends StatefulWidget {
  const _MessageBubble({
    required this.message,
    required this.isMine,
    required this.conversationId,
    required this.isClient,
    required this.maxWidth,
    this.currencyCode = 'MAD',
  });
  final MessageModel message;
  final bool isMine;
  final String conversationId;
  final bool isClient;
  final String currencyCode;
  final double maxWidth;

  @override
  State<_MessageBubble> createState() => _MessageBubbleState();
}

class _MessageBubbleState extends State<_MessageBubble> {
  MessageModel get message => widget.message;
  bool get isMine => widget.isMine;
  bool get _isBot => message.senderId.startsWith('bot_');
  String? _localStatus;

  String get _status => _localStatus ?? message.customRequestStatus ?? 'pending';

  BorderRadius _bubbleRadius(bool out) => BorderRadius.only(
        topLeft: const Radius.circular(18),
        topRight: const Radius.circular(18),
        bottomLeft: Radius.circular(out ? 18 : 6),
        bottomRight: Radius.circular(out ? 6 : 18),
      );

  Widget _image() => ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Image.network(
          message.imageUrl!,
          width: double.infinity,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => Container(
            height: 110,
            color: AppColors.beige,
            alignment: Alignment.center,
            child: const Icon(Icons.broken_image_outlined,
                color: AppColors.textDisabled),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final timeStr = DateFormat('HH:mm').format(message.sentAt);

    // Automatic reply (bot / Zayna): shown on the salon's side with an
    // "auto reply" pill above the bubble.
    if (_isBot) {
      final out = !widget.isClient;
      return Align(
        alignment: out ? Alignment.centerRight : Alignment.centerLeft,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: widget.maxWidth),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              crossAxisAlignment:
                  out ? CrossAxisAlignment.end : CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Pill(
                    l?.tr('chat_auto_reply') ?? 'Réponse automatique',
                    icon: Icons.auto_awesome,
                    bg: AppColors.greenDark,
                    fg: AppColors.greenMint,
                    height: 20,
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: out ? AppColors.green : Colors.white,
                    borderRadius: _bubbleRadius(out),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(message.text,
                          style: AppText.body(14,
                              c: out ? Colors.white : AppColors.greenDeep,
                              h: 1.45)),
                      const SizedBox(height: 4),
                      Text(timeStr,
                          style: AppText.body(10.5,
                              w: FontWeight.w600,
                              c: out ? Colors.white70 : AppColors.textMuted)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (message.type == 'custom_request') {
      return _customRequestCard(l, timeStr);
    }

    return Align(
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: widget.maxWidth),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: isMine ? AppColors.green : Colors.white,
            borderRadius: _bubbleRadius(isMine),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              // Image
              if (message.imageUrl != null && message.imageUrl!.isNotEmpty) ...[
                _image(),
                const SizedBox(height: 6),
              ],
              // Text
              if (message.text.isNotEmpty)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  widthFactor: 1,
                  child: Text(message.text,
                      style: AppText.body(14,
                          c: isMine ? Colors.white : AppColors.greenDeep,
                          h: 1.45)),
                ),
              const SizedBox(height: 4),
              Text(timeStr,
                  style: AppText.body(10.5,
                      w: FontWeight.w600,
                      c: isMine ? Colors.white70 : AppColors.textMuted)),
            ],
          ),
        ),
      ),
    );
  }

  /// "Demande personnalisée" card: photo, description, status pill and —
  /// for the owner on a pending request — Refuser / Accepter.
  Widget _customRequestCard(AppLocalizations? l, String timeStr) {
    final width = widget.maxWidth.clamp(0.0, 360.0);
    final Widget statusPill = switch (_status) {
      'approved' => Pill(l?.tr('chat_request_approved') ?? 'Accepté',
          icon: Icons.check_circle,
          bg: AppColors.greenLight,
          fg: AppColors.greenOk,
          height: 22),
      'rejected' => Pill(l?.tr('chat_request_rejected') ?? 'Refusé',
          icon: Icons.cancel,
          bg: AppColors.redBg,
          fg: AppColors.redFg,
          height: 22),
      _ => Pill(l?.tr('chat_request_pending') ?? 'En attente',
          bg: AppColors.amberBg, fg: AppColors.amberFg, height: 22),
    };

    return Align(
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: SizedBox(
          width: width,
          child: AppCard(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Icon(Icons.brush_outlined,
                        size: 14, color: AppColors.green),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        (l?.tr('chat_custom_request') ??
                                'Demande personnalisée')
                            .toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.label().copyWith(fontSize: 11),
                      ),
                    ),
                    const SizedBox(width: 6),
                    statusPill,
                  ],
                ),
                if (message.imageUrl != null &&
                    message.imageUrl!.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  _image(),
                ],
                if (message.clientPhone != null &&
                    message.clientPhone!.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Row(children: [
                    const Icon(Icons.phone_outlined,
                        size: 14, color: AppColors.green),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(message.clientPhone!,
                          style: AppText.body(12.5,
                              w: FontWeight.w700, c: AppColors.green)),
                    ),
                  ]),
                ],
                if (message.text.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(message.text, style: AppText.body(13.5, h: 1.45)),
                ],
                // Already answered: proposed price · duration
                if (_status != 'pending' && message.proposedPrice != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: AppColors.beige,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '${CurrencyHelper.format(message.proposedPrice!, widget.currencyCode)} · ${message.proposedDuration ?? 30} min',
                      style: AppText.body(13, w: FontWeight.w700),
                    ),
                  ),
                ],
                const SizedBox(height: 6),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: Text(timeStr,
                      style: AppText.body(10.5,
                          w: FontWeight.w600, c: AppColors.textMuted)),
                ),
                // Accept/Reject buttons for owner on pending custom requests
                if (_status == 'pending' && !widget.isClient) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: DangerButton(
                          l?.tr('chat_reject') ?? 'Refuser',
                          height: 42,
                          onTap: () => _rejectRequest(l),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: PrimaryButton(
                          l?.tr('chat_accept') ?? 'Accepter',
                          icon: Icons.check,
                          height: 42,
                          onTap: () => _showApproveDialog(l),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showApproveDialog(AppLocalizations? l) async {
    final nameCtrl = TextEditingController();
    final priceCtrl = TextEditingController();
    final durationCtrl = TextEditingController(text: '30');

    // Load team members for assignment
    final parts = widget.conversationId.split('_');
    List<TeamMemberModel> teamMembers = [];
    if (parts.length >= 2) {
      final salonId = parts.sublist(1).join('_');
      final snap = await FirebaseFirestore.instance
          .collection('salons').doc(salonId).collection('teamMembers')
          .where('isActive', isEqualTo: true).get();
      teamMembers = snap.docs.map((d) => TeamMemberModel.fromFirestore(d)).toList();
    }

    TeamMemberModel? selectedMember;

    if (!mounted) return;
    showAdaptiveSheet(
      context,
      title: l?.tr('chat_approve_title') ?? 'Créer la prestation',
      heightFactor: .85,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            AppField(
              controller: nameCtrl,
              label: l?.tr('chat_approve_name') ?? 'Nom de la prestation',
              hint: l?.tr('chat_approve_name_hint') ??
                  'Ex: Coupe dégradé personnalisée',
            ),
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: AppField(
                    controller: priceCtrl,
                    keyboard: TextInputType.number,
                    label: l?.tr('chat_approve_price') ??
                        'Prix (${widget.currencyCode})',
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: AppField(
                    controller: durationCtrl,
                    keyboard: TextInputType.number,
                    label: l?.tr('chat_approve_duration') ?? 'Durée (min)',
                  ),
                ),
              ],
            ),
            if (teamMembers.isNotEmpty) ...[
              const SizedBox(height: 14),
              FieldLabel(l?.tr('chat_approve_assign') ?? 'Assigner à'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: teamMembers.map((m) {
                  final isSelected = selectedMember?.id == m.id;
                  return Material(
                    color: isSelected ? AppColors.greenLight : Colors.white,
                    shape: StadiumBorder(
                      side: BorderSide(
                        color: isSelected ? AppColors.green : AppColors.border,
                        width: isSelected ? 2 : 1,
                      ),
                    ),
                    child: InkWell(
                      customBorder: const StadiumBorder(),
                      onTap: () => setDialogState(() {
                        selectedMember = isSelected ? null : m;
                      }),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(5, 5, 14, 5),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            MemberAvatar(
                                name: m.name, photoUrl: m.photoUrl, radius: 14),
                            const SizedBox(width: 8),
                            Text(m.name,
                                style: AppText.body(13,
                                    w: isSelected
                                        ? FontWeight.w700
                                        : FontWeight.w600,
                                    c: isSelected
                                        ? AppColors.greenOk
                                        : AppColors.greenDeep)),
                          ],
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
            const SizedBox(height: 20),
            PrimaryButton(
              l?.tr('chat_approve_confirm') ?? 'Confirmer',
              onTap: () async {
                final name = nameCtrl.text.trim();
                final price = double.tryParse(priceCtrl.text.trim());
                final duration = int.tryParse(durationCtrl.text.trim()) ?? 30;
                if (price == null || price <= 0) return;

                Navigator.pop(ctx);
                await _approveRequest(name.isEmpty ? null : name, price, duration, assignedMember: selectedMember);
              },
            ),
            const SizedBox(height: 8),
            SoftButton(
              l?.tr('common_cancel') ?? 'Annuler',
              onTap: () => Navigator.pop(ctx),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _approveRequest(String? customName, double price, int duration, {TeamMemberModel? assignedMember}) async {
    final serviceName = customName ?? (message.text.isNotEmpty ? message.text : 'Prestation personnalisée');

    // Stamp the service name on the message doc so the CF that fires on
    // status==approved can include it in the client notification body
    // (the client-side notif write was moved server-side because the
    // auth.uid rule rejects an owner write with `userId: clientId`).
    await MessageService().updateCustomRequest(
      convId: widget.conversationId,
      messageId: message.id,
      status: 'approved',
      proposedPrice: price,
      proposedDuration: duration,
      proposedServiceName: serviceName,
    );

    final parts = widget.conversationId.split('_');
    if (parts.length >= 2) {
      final clientId = parts[0];
      final salonId = parts.sublist(1).join('_');

      // Read-modify-write of the services array inside a transaction: a
      // plain get + update could overwrite a concurrent edit (services
      // screen, Zayna owner tools). Failure is surfaced, not swallowed.
      final salonRef = FirebaseFirestore.instance.collection('salons').doc(salonId);
      try {
        await FirebaseFirestore.instance.runTransaction((tx) async {
        final salonDoc = await tx.get(salonRef);
        if (!salonDoc.exists) return;
        // Create personalized service visible only to this client
        final services = List<Map<String, dynamic>>.from(salonDoc.data()?['services'] ?? []);
        services.add({
          'name': serviceName,
          'category': 'Personnalisé',
          'price': price,
          'duration': duration,
          'description': '',
          'visibleTo': [clientId],
          if (message.imageUrl != null) 'imageUrl': message.imageUrl,
          if (assignedMember != null) 'assignedMembers': [assignedMember.name],
        });
        tx.update(salonRef, {'services': services});
        });
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(AppLocalizations.of(context)?.tr('common_save_error') ??
                'Enregistrement impossible. Réessayez.'),
            backgroundColor: Colors.red,
          ));
        }
        return;
      }
    }

    if (mounted) setState(() => _localStatus = 'approved');
  }

  Future<void> _rejectRequest(AppLocalizations? l) async {
    await MessageService().updateCustomRequest(
      convId: widget.conversationId,
      messageId: message.id,
      status: 'rejected',
    );
    if (mounted) setState(() => _localStatus = 'rejected');
  }
}

// ── Quick reply bar (owner only) ──────────────────────────────────────────────

class _QuickReplyBar extends StatelessWidget {
  const _QuickReplyBar(
      {required this.replies, required this.onTap, this.wrap = false});
  final List<Map<String, String>> replies;
  final void Function(String text) onTap;

  /// Web dashboard: chips wrap on several lines (no horizontal-only
  /// scroll with a mouse).
  final bool wrap;

  Widget _chip(Map<String, String> r) => Material(
        color: Colors.white,
        shape: const StadiumBorder(
            side: BorderSide(color: AppColors.secondary300)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          hoverColor: wrap ? AppColors.greenSoft : null,
          onTap: () => onTap(r['text']!),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Center(
              widthFactor: wrap ? 1 : null,
              child: Text(r['label']!,
                  style: AppText.body(12.5, w: FontWeight.w700)),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (wrap) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final r in replies) SizedBox(height: 32, child: _chip(r)),
            ],
          ),
        ),
      );
    }
    return SizedBox(
      height: 36,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: replies.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (_, i) => _chip(replies[i]),
      ),
    );
  }
}

// ── Input bar ─────────────────────────────────────────────────────────────────

class _InputBar extends StatelessWidget {
  const _InputBar({
    required this.controller,
    required this.sending,
    required this.onSend,
    required this.hintText,
    this.focusNode,
    this.wide = false,
  });
  final TextEditingController controller;
  final bool sending;
  final VoidCallback onSend;
  final String hintText;

  /// Web dashboard: carries the Enter-to-send key handler.
  final FocusNode? focusNode;

  /// Web dashboard: 16 px field radius, 2 px green focus ring.
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final fieldBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(wide ? 16 : 23),
      borderSide: const BorderSide(color: AppColors.border),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              maxLines: wide ? 5 : 4,
              minLines: 1,
              textCapitalization: TextCapitalization.sentences,
              style: AppText.body(14.5, w: FontWeight.w500),
              decoration: InputDecoration(
                hintText: hintText,
                filled: true,
                fillColor: Colors.white,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                border: fieldBorder,
                enabledBorder: fieldBorder,
                focusedBorder: fieldBorder.copyWith(
                    borderSide:
                        BorderSide(color: AppColors.green, width: wide ? 2 : 1.5)),
              ),
              onSubmitted: (_) => onSend(),
            ),
          ),
          const SizedBox(width: 8),
          Material(
            color: sending ? AppColors.secondary300 : AppColors.green,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: sending ? null : onSend,
              child: SizedBox(
                width: 46,
                height: 46,
                child: sending
                    ? const Padding(
                        padding: EdgeInsets.all(13),
                        child: CircularProgressIndicator(
                            color: Colors.white, strokeWidth: 2),
                      )
                    : const Icon(Icons.send_rounded,
                        color: Colors.white, size: 20),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
