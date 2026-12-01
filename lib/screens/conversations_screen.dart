import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../models/conversation_model.dart';
import '../providers/messaging_providers.dart';
import '../services/message_service.dart';
import '../widgets/ds/desktop.dart';
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';
import 'chat_screen.dart';
import '../services/app_localizations.dart';

/// Messages : liste des conversations.
/// Téléphone : liste seule, la conversation s'ouvre en push.
/// Tablette : maître-détail — liste à gauche, conversation ouverte à droite.
class ConversationsScreen extends ConsumerStatefulWidget {
  const ConversationsScreen({
    super.key,
    required this.currentUserId,
    required this.isClient,
    this.salonId,
  });

  final String currentUserId;
  final bool isClient;

  /// Required when [isClient] is false — the owner's salon ID.
  final String? salonId;

  @override
  ConsumerState<ConversationsScreen> createState() =>
      _ConversationsScreenState();
}

class _ConversationsScreenState extends ConsumerState<ConversationsScreen> {
  /// Tablet only: conversation shown in the right-hand pane. Nothing is
  /// auto-selected — opening a chat marks it read, which must stay an
  /// explicit user action.
  String? _selectedId;

  String _otherName(ConversationModel c) =>
      widget.isClient ? c.salonName : c.clientName;

  void _open(ConversationModel conv, bool tablet) {
    if (tablet) {
      setState(() => _selectedId = conv.id);
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChatScreen(
          conversationId: conv.id,
          currentUserId: widget.currentUserId,
          isClient: widget.isClient,
          otherPartyName: _otherName(conv),
        ),
      ),
    );
  }

  /// Web dashboard (window >= 1100): header, then one white card holding
  /// the 360 px conversation list and the open chat.
  Widget _buildWide(
    AsyncValue<List<ConversationModel>> convosAsync,
    List<ConversationModel> convs,
    bool canPop,
    AppLocalizations? l,
  ) {
    ConversationModel? selected;
    for (final c in convs) {
      if (c.id == _selectedId) {
        selected = c;
        break;
      }
    }

    final Widget list = convosAsync.when(
      loading: () => const Center(
        child: CircularProgressIndicator(color: AppColors.green),
      ),
      error: (e, _) => Center(
        child: EmptyState(
          icon: Icons.error_outline_rounded,
          boxed: false,
          title: l?.tr('common_error_retry') ??
              'Une erreur est survenue. Réessayez.',
        ),
      ),
      data: (items) {
        if (items.isEmpty) {
          return SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
            child: EmptyState(
              icon: Icons.chat_bubble_outline_rounded,
              boxed: false,
              title:
                  l?.tr('conversations_empty_title') ?? 'Aucune conversation',
              text: widget.isClient
                  ? (l?.tr('conversations_empty_client') ??
                      'Contactez un salon depuis son profil.')
                  : (l?.tr('conversations_empty_owner') ??
                      'Les clients peuvent vous envoyer des messages depuis votre profil.'),
            ),
          );
        }
        return ListView.separated(
          padding: const EdgeInsets.symmetric(vertical: 6),
          itemCount: items.length,
          separatorBuilder: (_, _) =>
              const Divider(height: 1, thickness: 1, color: AppColors.divider),
          itemBuilder: (_, i) => _ConversationTile(
            key: ValueKey(items[i].id),
            conv: items[i],
            isClient: widget.isClient,
            selected: items[i].id == _selectedId,
            accent: true,
            onTap: () => _open(items[i], true),
          ),
        );
      },
    );

    return Scaffold(
      backgroundColor: AppColors.cream,
      body: DeskPage(
        scroll: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DeskHeader(
              l?.tr('conversations_title') ?? 'Messages',
              onBack: canPop ? () => Navigator.pop(context) : null,
            ),
            const SizedBox(height: 16),
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: AppColors.white,
                  borderRadius: BorderRadius.circular(AppRadius.card),
                  boxShadow: AppShadows.card,
                ),
                clipBehavior: Clip.antiAlias,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      width: 360,
                      decoration: const BoxDecoration(
                        border: BorderDirectional(
                            end: BorderSide(color: AppColors.divider)),
                      ),
                      child: list,
                    ),
                    Expanded(
                      child: selected == null
                          ? ColoredBox(
                              color: AppColors.cream,
                              child: Center(
                                child: EmptyState(
                                  icon: Icons.forum_outlined,
                                  boxed: false,
                                  title: l?.tr('conversations_select_title') ??
                                      'Sélectionnez une conversation',
                                  text: convs.isEmpty
                                      ? null
                                      : (l?.tr('conversations_select_text') ??
                                          'Choisissez une discussion dans la liste pour l\'afficher ici.'),
                                ),
                              ),
                            )
                          : ChatScreen(
                              key: ValueKey(selected.id),
                              conversationId: selected.id,
                              currentUserId: widget.currentUserId,
                              isClient: widget.isClient,
                              otherPartyName: _otherName(selected),
                              showBack: false,
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tablet = isTablet(context);
    final canPop = ModalRoute.of(context)?.canPop ?? false;
    final convosAsync = widget.isClient
        ? ref.watch(clientConversationsProvider(widget.currentUserId))
        : ref.watch(ownerConversationsProvider(widget.salonId!));

    final List<ConversationModel> convs = convosAsync.valueOrNull ?? const [];

    final Widget content = convosAsync.when(
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(vertical: 48),
        child: Center(
          child: CircularProgressIndicator(color: AppColors.green),
        ),
      ),
      error: (e, _) => EmptyState(
        icon: Icons.error_outline_rounded,
        title: l?.tr('common_error_retry') ??
            'Une erreur est survenue. Réessayez.',
      ),
      data: (list) {
        if (list.isEmpty) {
          return EmptyState(
            icon: Icons.chat_bubble_outline_rounded,
            boxed: false,
            title: l?.tr('conversations_empty_title') ?? 'Aucune conversation',
            text: widget.isClient
                ? (l?.tr('conversations_empty_client') ??
                    'Contactez un salon depuis son profil.')
                : (l?.tr('conversations_empty_owner') ??
                    'Les clients peuvent vous envoyer des messages depuis votre profil.'),
          );
        }
        // DividedList look, with the content clipped to the card radius so
        // the tablet selection highlight follows the rounded corners.
        return Container(
          decoration: BoxDecoration(
            color: AppColors.white,
            borderRadius: BorderRadius.circular(AppRadius.card),
            boxShadow: AppShadows.card,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.card),
            child: Column(children: [
              for (var i = 0; i < list.length; i++) ...[
                if (i > 0)
                  const Divider(
                      height: 1, thickness: 1, color: AppColors.divider),
                _ConversationTile(
                  key: ValueKey(list[i].id),
                  conv: list[i],
                  isClient: widget.isClient,
                  selected: tablet && list[i].id == _selectedId,
                  onTap: () => _open(list[i], tablet),
                ),
              ],
            ]),
          ),
        );
      },
    );

    if (isWideLayout(context)) {
      return _buildWide(convosAsync, convs, canPop, l);
    }

    final master = ListView(
      padding: const EdgeInsets.fromLTRB(
          AppSpace.screen, 12, AppSpace.screen, 24),
      children: [
        ScreenTitle(
          l?.tr('conversations_title') ?? 'Messages',
          onBack: canPop ? () => Navigator.pop(context) : null,
        ),
        const SizedBox(height: 16),
        content,
      ],
    );

    if (!tablet) {
      return Scaffold(
        backgroundColor: AppColors.cream,
        body: SafeArea(bottom: false, child: master),
      );
    }

    // ── Tablet: master-detail ──
    ConversationModel? selected;
    for (final c in convs) {
      if (c.id == _selectedId) {
        selected = c;
        break;
      }
    }

    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        bottom: false,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: 340,
              decoration: const BoxDecoration(
                border: Border(right: BorderSide(color: AppColors.border)),
              ),
              child: master,
            ),
            Expanded(
              child: selected == null
                  ? Center(
                      child: EmptyState(
                        icon: Icons.forum_outlined,
                        boxed: false,
                        title: l?.tr('conversations_select_title') ??
                            'Sélectionnez une conversation',
                        text: convs.isEmpty
                            ? null
                            : (l?.tr('conversations_select_text') ??
                                'Choisissez une discussion dans la liste pour l\'afficher ici.'),
                      ),
                    )
                  : ChatScreen(
                      key: ValueKey(selected.id),
                      conversationId: selected.id,
                      currentUserId: widget.currentUserId,
                      isClient: widget.isClient,
                      otherPartyName: _otherName(selected),
                      showBack: false,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Conversation tile ─────────────────────────────────────────────────────────

class _ConversationTile extends StatelessWidget {
  const _ConversationTile({
    super.key,
    required this.conv,
    required this.isClient,
    required this.selected,
    required this.onTap,
    this.accent = false,
  });
  final ConversationModel conv;
  final bool isClient;
  final bool selected;
  final VoidCallback onTap;

  /// Web dashboard: beige hover + green start border on the selected row.
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final unread = isClient ? conv.unreadByClient : conv.unreadByOwner;
    final hasUnread = unread > 0;
    final otherName = isClient ? conv.salonName : conv.clientName;

    final now = DateTime.now();
    final msgDate = conv.lastMessageAt;
    final isToday = msgDate.year == now.year &&
        msgDate.month == now.month &&
        msgDate.day == now.day;
    final timeLabel = isToday
        ? DateFormat('HH:mm').format(msgDate)
        : DateFormat('d MMM', Localizations.localeOf(context).languageCode)
            .format(msgDate);

    return Material(
      color: selected ? AppColors.greenSoft : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        hoverColor: accent ? AppColors.beige : null,
        child: Container(
          decoration: accent
              ? BoxDecoration(
                  border: BorderDirectional(
                    start: BorderSide(
                        color: selected ? AppColors.green : Colors.transparent,
                        width: 3),
                  ),
                )
              : null,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Avatar(
                otherName.isNotEmpty ? otherName : '?',
                size: 46,
                serif: true,
                initials:
                    otherName.isNotEmpty ? otherName[0].toUpperCase() : '?',
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            otherName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.body(15,
                                w: hasUnread
                                    ? FontWeight.w800
                                    : FontWeight.w700),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          timeLabel,
                          style: AppText.body(12,
                              w: hasUnread ? FontWeight.w700 : FontWeight.w600,
                              c: hasUnread
                                  ? AppColors.green
                                  : AppColors.textMuted),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            conv.lastMessage.isNotEmpty
                                ? MessageService.displayPreview(
                                    conv.lastMessage,
                                    AppLocalizations.of(context))
                                : '…',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppText.body(13,
                                w: hasUnread
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                c: hasUnread
                                    ? AppColors.greenDeep
                                    : AppColors.textMuted),
                          ),
                        ),
                        if (hasUnread) ...[
                          const SizedBox(width: 8),
                          CountBadge(unread,
                              bg: AppColors.green, fg: Colors.white),
                        ],
                      ],
                    ),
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
