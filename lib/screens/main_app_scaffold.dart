import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/app_localizations.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../models/user_model.dart';
import '../providers/auth_providers.dart';
import '../providers/owner_providers.dart';
import '../providers/team_providers.dart';
import '../utils/page_transitions.dart';
import '../widgets/ds/ui.dart';
import '../widgets/member_avatar.dart';
import 'client_profile_screen.dart';
import 'conversations_screen.dart';
import 'gerant_conges_screen.dart';
import 'notifications_screen.dart';
import 'owner_appointments_screen.dart';
import 'owner_finances_screen.dart';
import 'owner_home_screen.dart';
import 'owner_promotions_screen.dart';
import 'owner_boutique_screen.dart';
import 'owner_salon_screen.dart';
import 'owner_agenda_screen.dart';
import 'owner_clients_screen.dart';
import 'owner_statistics_screen.dart';
import 'owner_stripe_connect_screen.dart';
import 'owner_subscription_screen.dart';
import 'owner_team_screen.dart';
import 'owner_services_screen.dart';

class MainAppScaffold extends ConsumerStatefulWidget {
  final UserModel userModel;
  const MainAppScaffold({super.key, required this.userModel});

  @override
  ConsumerState<MainAppScaffold> createState() => _MainAppScaffoldState();
}

/// One navigation destination, shared by the "+" quick actions (phone) and
/// the sidebar (tablet) so both always expose the same screens per role.
class _NavEntry {
  final String key;
  final IconData icon;
  final String label;
  final String? sub;
  final Color bg;
  final Color fg;
  final Widget Function() screen;
  const _NavEntry(
    this.key,
    this.icon,
    this.label,
    this.screen, {
    this.sub,
    this.bg = AppColors.beige,
    this.fg = AppColors.greenDeep,
  });
}

class _MainAppScaffoldState extends ConsumerState<MainAppScaffold> {
  int _currentIndex = 0;

  bool _isTablet(BuildContext context) =>
      MediaQuery.sizeOf(context).shortestSide >= 600;

  @override
  Widget build(BuildContext context) {
    final activeMember = ref.watch(activeTeamMemberProvider);
    final isGerant = activeMember?.role == 'gerant';

    if (_isTablet(context)) {
      SystemChrome.setPreferredOrientations(DeviceOrientation.values);
      return _buildTabletLayout(isGerant);
    }
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]);
    return _buildMobileLayout(isGerant);
  }

  // ═══════════════════════════════════════════════════════════════
  // DESTINATIONS
  // ═══════════════════════════════════════════════════════════════

  /// Secondary screens (phone "+" sheet). Gérant logged in with their own
  /// code: conversations, inventory and shop orders are owner-only in the
  /// rules (screens rendered empty / PERMISSION_DENIED), so they're hidden.
  List<_NavEntry> _secondaryEntries(bool isGerant) {
    final l = AppLocalizations.of(context);
    final isCodeSession = ref.read(employeeSessionProvider).value != null;
    final currency = ref.read(ownerSalonProvider).value?.currency ?? 'MAD';
    final uid = widget.userModel.id;
    return [
      _NavEntry(
        'agenda',
        Icons.calendar_month_outlined,
        l?.tr('menu_agenda') ?? 'Agenda',
        () => OwnerAgendaScreen(salonId: uid, currency: currency),
        sub: l?.tr('menu_team_planning') ?? 'Planning de l\'équipe',
        bg: AppColors.greenLight,
        fg: AppColors.greenOk,
      ),
      _NavEntry(
        'services',
        Icons.content_cut,
        l?.tr('menu_manage_services') ?? 'Gérer les services',
        () => const OwnerServicesScreen(),
        sub:
            l?.tr('menu_manage_services_desc') ??
            'Ajouter ou modifier vos services',
        bg: AppColors.goldBg,
        fg: AppColors.goldFg,
      ),
      if (!isCodeSession)
        _NavEntry(
          'messages',
          Icons.chat_bubble_outline,
          l?.tr('menu_messages') ?? 'Messages',
          () => ConversationsScreen(
            currentUserId: uid,
            isClient: false,
            salonId: uid,
          ),
          sub: l?.tr('menu_messages_desc') ?? 'Conversations avec les clients',
          bg: AppColors.blueBg,
          fg: AppColors.blueFg,
        ),
      _NavEntry(
        'finances',
        Icons.payments_outlined,
        l?.tr('menu_finances') ?? 'Finances',
        () => const OwnerFinancesScreen(),
        sub: l?.tr('menu_finances_desc') ?? 'Charges, revenus et bénéfice net',
        bg: AppColors.greenLight,
        fg: AppColors.greenOk,
      ),
      // Promotions — visible to owner AND gérant (gérant needs it to
      // validate Google review rewards).
      _NavEntry(
        'promos',
        Icons.sell_outlined,
        l?.tr('menu_promotions') ?? 'Offres & Promotions',
        () => const OwnerPromotionsScreen(),
        sub:
            l?.tr('menu_promotions_desc') ??
            'Réductions, codes promo et offres spéciales',
        bg: AppColors.orangeBg,
        fg: AppColors.orangeFg,
      ),
      if (!isCodeSession)
        _NavEntry(
          'products',
          Icons.inventory_2_outlined,
          l?.tr('inventory_title') ?? 'Stock & Produits',
          () => const OwnerBoutiqueScreen(),
          sub:
              l?.tr('products_menu_desc') ?? 'Vente, consommables et commandes',
          bg: AppColors.goldBg,
          fg: AppColors.goldFg,
        ),
      if (!isGerant)
        _NavEntry(
          'team',
          Icons.groups_outlined,
          l?.tr('menu_team') ?? 'Mon Équipe',
          () => const OwnerTeamScreen(),
          sub: l?.tr('menu_team_desc') ?? 'Membres, rôles et disponibilités',
          bg: AppColors.blueBg,
          fg: AppColors.blueFg,
        ),
      _NavEntry(
        'clients',
        Icons.favorite_outline,
        l?.tr('menu_clients') ?? 'Mes clients',
        () => const OwnerClientsScreen(),
        sub: l?.tr('menu_clients_desc') ?? 'Historique, contacts et fidélité',
        bg: AppColors.redBg,
        fg: AppColors.redFg,
      ),
      _NavEntry(
        'stats',
        Icons.bar_chart_rounded,
        l?.tr('menu_statistics') ?? 'Statistiques',
        () => const OwnerStatisticsScreen(),
        sub:
            l?.tr('menu_statistics_desc') ??
            'Analyses détaillées et performances',
        bg: AppColors.greenLight,
        fg: AppColors.greenOk,
      ),
      // Subscription + card payments — owner only: a gérant can't change
      // the salon's plan or payout account.
      if (!isGerant)
        _NavEntry(
          'subscription',
          Icons.workspace_premium_outlined,
          l?.tr('menu_subscription') ?? 'Mon abonnement',
          () => const OwnerSubscriptionScreen(),
          sub: l?.tr('menu_subscription_desc') ?? 'Plan et essai',
          bg: AppColors.goldBg,
          fg: AppColors.goldFg,
        ),
      if (!isGerant)
        _NavEntry(
          'cards',
          Icons.credit_card,
          l?.tr('menu_card_payments') ?? 'Paiements par carte',
          () => const OwnerStripeConnectScreen(),
          sub:
              l?.tr('menu_card_payments_desc') ??
              'Configurer les paiements par carte',
          bg: AppColors.blueBg,
          fg: AppColors.blueFg,
        ),
    ];
  }

  /// Tablet sidebar: the phone tabs + every secondary screen, in the
  /// mockup's order.
  List<_NavEntry> _sidebarEntries(bool isGerant) {
    final l = AppLocalizations.of(context);
    final byKey = {for (final e in _secondaryEntries(isGerant)) e.key: e};
    _NavEntry? s(String key, String label) {
      final e = byKey[key];
      return e == null ? null : _NavEntry(e.key, e.icon, label, e.screen);
    }

    return [
      _NavEntry(
        'home',
        Icons.home_outlined,
        l?.tr('nav_home') ?? 'Accueil',
        () => const OwnerHomeScreen(),
      ),
      _NavEntry(
        'rdv',
        Icons.schedule,
        l?.tr('nav_appointments') ?? 'Rendez-vous',
        () => const OwnerAppointmentsScreen(),
      ),
      s('agenda', l?.tr('menu_agenda') ?? 'Agenda'),
      if (!isGerant)
        _NavEntry(
          'salon',
          Icons.storefront_outlined,
          l?.tr('nav_salon') ?? 'Salon',
          () => const OwnerSalonScreen(),
        ),
      s('services', l?.tr('menu_services') ?? 'Services'),
      s('messages', l?.tr('menu_messages') ?? 'Messages'),
      s('finances', l?.tr('menu_finances') ?? 'Finances'),
      s('promos', l?.tr('menu_promotions') ?? 'Promotions'),
      s('products', l?.tr('inventory_title') ?? 'Stock & Produits'),
      s('team', l?.tr('menu_team') ?? 'Équipe'),
      if (isGerant)
        _NavEntry(
          'indispo',
          Icons.event_busy_outlined,
          l?.tr('nav_unavailability') ?? 'Indisponibilités',
          () => const GerantCongesScreen(),
        ),
      s('clients', l?.tr('menu_clients') ?? 'Clients'),
      s('stats', l?.tr('menu_statistics') ?? 'Statistiques'),
      s('cards', l?.tr('menu_card_payments') ?? 'Paiements par carte'),
      s('subscription', l?.tr('menu_subscription') ?? 'Abonnement'),
      _NavEntry(
        'profile',
        Icons.person_outline,
        l?.tr('nav_profile') ?? 'Profil',
        () => const ClientProfileScreen(),
      ),
    ].whereType<_NavEntry>().toList();
  }

  void _openNewAppointment(NavigatorState navigator) {
    final salon = ref.read(ownerSalonProvider).value;
    if (salon == null) return;
    final team = ref.read(ownerTeamProvider).value ?? [];
    showOwnerAddAppointmentSheet(
      navigator.context,
      salon: salon,
      teamMembers: team,
      onCreated: () => ref.invalidate(ownerAppointmentsRangeProvider),
    );
  }

  /// Avatar tap = profile switcher (shared device). A code-logged
  /// employee has no other profile.
  VoidCallback? _switchProfileAction() {
    if (ref.watch(employeeSessionProvider).value != null) return null;
    return () {
      ref.read(activeTeamMemberProvider.notifier).state = null;
      ref.read(profileSelectedProvider.notifier).state = false;
    };
  }

  // ═══════════════════════════════════════════════════════════════
  // TABLET LAYOUT — Sidebar + Content
  // ═══════════════════════════════════════════════════════════════

  Widget _buildTabletLayout(bool isGerant) {
    final l = AppLocalizations.of(context);
    final items = _sidebarEntries(isGerant);
    if (_currentIndex >= items.length) _currentIndex = 0;
    final activeMember = ref.watch(activeTeamMemberProvider);
    final name = activeMember?.name ?? widget.userModel.fullName;
    final roleLabel = activeMember == null
        ? (l?.tr('selector_owner') ?? 'Propriétaire')
        : activeMember.role == 'gerant'
        ? (l?.tr('team_role_manager') ?? 'Gérant(e)')
        : (l?.tr('team_role_member') ?? 'Employé(e)');
    final unread = ref.watch(unreadNotificationsCountProvider).value ?? 0;
    final switchProfile = _switchProfileAction();
    const sideBorder = BorderSide(color: Color(0xFFECE7DE));

    return Scaffold(
      backgroundColor: AppColors.cream,
      body: Row(
        children: [
          // ── Sidebar ──
          Container(
            width: 220,
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(right: sideBorder),
            ),
            child: SafeArea(
              right: false,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 18, 16, 12),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 38,
                              height: 38,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: AppColors.greenDark,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                'M',
                                style: AppText.display(17, c: AppColors.cream),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Text('Mon Salon', style: AppText.display(19)),
                          ],
                        ),
                        const SizedBox(height: 14),
                        PrimaryButton(
                          l?.tr('menu_new_appointment') ??
                              'Nouveau rendez-vous',
                          icon: Icons.add_rounded,
                          height: 46,
                          onTap: () =>
                              _openNewAppointment(Navigator.of(context)),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      itemCount: items.length,
                      itemBuilder: (_, i) {
                        final item = items[i];
                        final selected = i == _currentIndex;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 2),
                          child: Material(
                            color: selected
                                ? AppColors.greenLight
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(14),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(14),
                              onTap: () => setState(() => _currentIndex = i),
                              child: SizedBox(
                                height: 44,
                                child: Row(
                                  children: [
                                    const SizedBox(width: 12),
                                    Icon(
                                      item.icon,
                                      size: 19,
                                      color: selected
                                          ? AppColors.greenOk
                                          : AppColors.textMuted,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        item.label,
                                        overflow: TextOverflow.ellipsis,
                                        style: AppText.body(
                                          13.5,
                                          w: selected
                                              ? FontWeight.w800
                                              : FontWeight.w600,
                                          c: selected
                                              ? AppColors.greenDark
                                              : AppColors.greenDeep,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  // ── Active profile + notifications ──
                  Container(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                    decoration: const BoxDecoration(
                      border: Border(top: sideBorder),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: switchProfile,
                            child: Row(
                              children: [
                                MemberAvatar(
                                  name: name,
                                  photoUrl:
                                      activeMember?.photoUrl ??
                                      widget.userModel.profileImageUrl,
                                  radius: 20,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: AppText.body(
                                          13.5,
                                          w: FontWeight.w700,
                                        ),
                                      ),
                                      Text(
                                        roleLabel,
                                        style: AppText.muted(11.5),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        RoundIconButton(
                          icon: Icons.notifications_none_rounded,
                          bg: AppColors.cream,
                          size: 44,
                          badge: unread,
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const NotificationsScreen(),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          // ── Content ──
          Expanded(child: items[_currentIndex].screen()),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════════
  // MOBILE LAYOUT — Bottom bar + "+" quick actions
  // ═══════════════════════════════════════════════════════════════

  static const List<Widget> _ownerScreens = [
    OwnerHomeScreen(),
    OwnerAppointmentsScreen(),
    OwnerSalonScreen(),
    ClientProfileScreen(),
  ];

  static const List<Widget> _gerantScreens = [
    OwnerHomeScreen(),
    OwnerAppointmentsScreen(),
    GerantCongesScreen(),
    ClientProfileScreen(),
  ];

  Widget _buildMobileLayout(bool isGerant) {
    final screens = isGerant ? _gerantScreens : _ownerScreens;
    final mobileIndex = _currentIndex < screens.length ? _currentIndex : 0;

    return Scaffold(
      backgroundColor: AppColors.cream,
      body: screens[mobileIndex],
      bottomNavigationBar: _buildBottomNav(isGerant),
      floatingActionButton: _buildOwnerFAB(),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerDocked,
    );
  }

  Widget _buildOwnerFAB() {
    return Container(
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: Color(0x522E3A28),
            blurRadius: 20,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: FloatingActionButton(
        onPressed: _showOwnerMenu,
        elevation: 0,
        backgroundColor: AppColors.greenDark,
        shape: const CircleBorder(
          side: BorderSide(color: Colors.white, width: 4),
        ),
        child: const Icon(Icons.add_rounded, color: Colors.white, size: 28),
      ),
    );
  }

  void _showOwnerMenu() {
    final l = AppLocalizations.of(context);
    // Capture the NavigatorState once. The onTap closures below run after
    // the user lands back here from another screen (e.g. Mon Abonnement
    // → upgrade), at which point this State may have been rebuilt by a
    // provider stream (salon plan change) and accessing `State.context`
    // throws "widget unmounted". `navigator` doesn't depend on the State
    // staying mounted — the NavigatorState lives at the MaterialApp root.
    final navigator = Navigator.of(context);
    final isGerant = ref.read(activeTeamMemberProvider)?.role == 'gerant';
    final items = _secondaryEntries(isGerant);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => FractionallySizedBox(
        heightFactor: .88,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          l?.tr('menu_quick_actions') ?? 'Actions rapides',
                          style: AppText.title(24),
                        ),
                      ),
                      RoundIconButton(
                        icon: Icons.close_rounded,
                        bg: AppColors.beige,
                        size: 40,
                        onTap: () => navigator.pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  // "+" = create first: the most frequent action.
                  PrimaryButton(
                    l?.tr('menu_new_appointment') ?? 'Nouveau rendez-vous',
                    icon: Icons.add_rounded,
                    onTap: () {
                      navigator.pop();
                      _openNewAppointment(navigator);
                    },
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 40),
                itemCount: items.length,
                separatorBuilder: (_, __) =>
                    const Divider(height: 1, color: AppColors.divider),
                itemBuilder: (_, i) {
                  final it = items[i];
                  return ListRow(
                    leading: IconTile(
                      it.icon,
                      bg: it.bg,
                      fg: it.fg,
                      size: 40,
                      radius: 13,
                    ),
                    title: it.label,
                    subtitle: it.sub,
                    chevron: true,
                    onTap: () {
                      navigator.pop();
                      navigator.pushSlide(it.screen());
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomNav(bool isGerant) {
    final l = AppLocalizations.of(context);
    // No Material elevation: its shadow follows the notch and draws a grey
    // crescent under the "+". A soft top shadow on a box instead.
    return DecoratedBox(
      decoration: const BoxDecoration(
        boxShadow: [
          BoxShadow(
            color: Color(0x142E3A28),
            blurRadius: 16,
            offset: Offset(0, -4),
          ),
        ],
      ),
      child: BottomAppBar(
        color: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: const CircularNotchedRectangle(),
        notchMargin: 8.0,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        height: 68,
        child: Row(
          children: [
            _buildNavItem(
              Icons.home_outlined,
              l?.tr('nav_home') ?? 'Accueil',
              0,
            ),
            _buildNavItem(
              Icons.calendar_today_outlined,
              l?.tr('nav_appointments') ?? 'RDV',
              1,
            ),
            const SizedBox(width: 84),
            isGerant
                ? _buildNavItem(
                    Icons.event_busy_outlined,
                    l?.tr('nav_unavailability') ?? 'Indispo',
                    2,
                  )
                : _buildNavItem(
                    Icons.storefront_outlined,
                    l?.tr('nav_salon') ?? 'Salon',
                    2,
                  ),
            _buildNavItem(
              Icons.person_outline,
              l?.tr('nav_profile') ?? 'Profil',
              3,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNavItem(IconData icon, String label, int index) {
    final selected = _currentIndex == index;
    final color = selected ? AppColors.green : AppColors.textMuted;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _currentIndex = index),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              width: 56,
              height: 32,
              decoration: BoxDecoration(
                color: selected
                    ? AppColors.green.withValues(alpha: .14)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Icon(icon, size: 22, color: color),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppText.body(
                11,
                w: selected ? FontWeight.w700 : FontWeight.w600,
                c: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
