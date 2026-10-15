import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/app_localizations.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import 'ds/ui.dart';

/// Web dashboard sign-in building blocks (large screens): the dark green
/// showcase panel, the "Propriétaire | Employé" header shared by the owner
/// and employee cards, and the "sign up in the mobile app" footer.

/// Route without transition: switching owner ⇄ employee reads as a tab
/// change inside the same card.
Route<T> instantRoute<T>(Widget page) => PageRouteBuilder<T>(
      pageBuilder: (_, __, ___) => page,
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
    );

/// Left 60 % panel: brand, a schematic agenda in a screen frame, tagline.
class AuthShowcasePanel extends StatelessWidget {
  const AuthShowcasePanel({super.key});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Container(
      color: AppColors.greenDark,
      padding: const EdgeInsets.symmetric(horizontal: 72, vertical: 64),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(11),
                  child: Image.asset('assets/icone.png', width: 36, height: 36),
                ),
                const SizedBox(width: 10),
                Text(l?.tr('login_title') ?? 'Mon Salon Pro', style: AppText.display(20, c: AppColors.cream)),
              ]),
              const SizedBox(height: 40),
              const _AgendaSketch(),
              const SizedBox(height: 40),
              Text(
                l?.tr('welcome_title_1') ?? 'Votre salon, simplifié',
                style: AppText.display(48, c: AppColors.cream).copyWith(height: 1.08),
              ),
              const SizedBox(height: 14),
              Text(
                l?.tr('welcome_desc_1') ?? 'Gérez vos rendez-vous, votre équipe et vos clients en quelques clics.',
                style: AppText.body(17, c: AppColors.greenMint, h: 1.6),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Schematic agenda (sidebar, day chips, member columns with pastel
/// appointment blocks and a hatched time-off block) in a dark screen frame.
class _AgendaSketch extends StatelessWidget {
  const _AgendaSketch();

  static const _frame = Color(0xFF1F271B);

  Widget _block(double h, Color c) => Container(
        height: h,
        margin: const EdgeInsets.only(bottom: 6),
        decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(8)),
      );

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    Widget col(double top, List<Widget> blocks) =>
        Expanded(child: Padding(padding: EdgeInsets.only(top: top), child: Column(children: blocks)));
    return Container(
      constraints: const BoxConstraints(maxWidth: 620),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _frame,
        borderRadius: BorderRadius.circular(22),
        boxShadow: const [BoxShadow(color: Color(0x59000000), blurRadius: 60, offset: Offset(0, 30))],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Container(
          height: 300,
          color: AppColors.cream,
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Container(
              width: 52,
              decoration: const BoxDecoration(
                color: Colors.white,
                border: BorderDirectional(end: BorderSide(color: AppColors.border)),
              ),
              padding: const EdgeInsets.only(top: 14),
              child: Column(children: [
                Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(color: AppColors.greenDark, borderRadius: BorderRadius.circular(7))),
                for (final c in [AppColors.greenLight, AppColors.divider, AppColors.divider, AppColors.divider])
                  Container(
                    width: 22,
                    height: 8,
                    margin: const EdgeInsets.only(top: 10),
                    decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(4)),
                  ),
              ]),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(l?.tr('menu_agenda') ?? 'Agenda', style: AppText.display(15)),
                  const SizedBox(height: 10),
                  Row(children: [
                    for (var i = 0; i < 5; i++)
                      Expanded(
                        child: Container(
                          height: 26,
                          margin: EdgeInsetsDirectional.only(end: i == 4 ? 0 : 6),
                          decoration: BoxDecoration(
                            color: i == 2 ? AppColors.greenDark : Colors.white,
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                      ),
                  ]),
                  const SizedBox(height: 10),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10)),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        col(0, [_block(56, const Color(0xFFE3ECDD)), _block(34, const Color(0xFFE3ECDD)), _block(48, const Color(0xFFE3ECDD))]),
                        const SizedBox(width: 8),
                        col(24, [_block(70, AppColors.terraBg), _block(40, AppColors.terraBg)]),
                        const SizedBox(width: 8),
                        col(0, [
                          _block(40, AppColors.blueBg),
                          Container(
                            height: 30,
                            margin: const EdgeInsets.only(bottom: 6),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(8),
                              color: AppColors.beige,
                              border: Border.all(color: AppColors.beigeDark),
                            ),
                          ),
                          _block(60, AppColors.blueBg),
                        ]),
                        const SizedBox(width: 8),
                        col(40, [_block(50, AppColors.plumBg), _block(44, AppColors.plumBg)]),
                      ]),
                    ),
                  ),
                ]),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Logo, "Mon Salon Pro", subtitle and the Propriétaire | Employé switch.
class AuthRoleHeader extends StatelessWidget {
  const AuthRoleHeader({super.key, required this.selected, required this.onSelect});
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Center(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: Image.asset('assets/icone.png', width: 64, height: 64),
        ),
      ),
      const SizedBox(height: 12),
      Text(l?.tr('login_title') ?? 'Mon Salon Pro', textAlign: TextAlign.center, style: AppText.display(32)),
      const SizedBox(height: 6),
      Text(
        l?.tr('login_subtitle') ?? 'Connectez-vous pour gérer votre salon.',
        textAlign: TextAlign.center,
        style: AppText.muted(14.5),
      ),
      const SizedBox(height: 20),
      Segmented(
        items: [
          l?.tr('login_tab_owner') ?? 'Propriétaire',
          l?.tr('login_tab_employee') ?? 'Employé',
        ],
        selected: selected,
        onSelect: (i) {
          if (i != selected) onSelect(i);
        },
      ),
    ]);
  }
}

/// "Pas encore de compte ? L'inscription se fait dans l'app mobile…" + the
/// two store badges (the web dashboard has no sign-up).
class AuthStoreFooter extends StatelessWidget {
  const AuthStoreFooter({super.key});

  static const _appStore = 'https://apps.apple.com/ma/app/mon-salon-pro/id6760326230';
  static const _playStore = 'https://play.google.com/store/apps/details?id=com.blagence.monsalonpro';

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Container(
      padding: const EdgeInsets.only(top: 18),
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.divider))),
      child: Column(children: [
        Text.rich(
          TextSpan(children: [
            TextSpan(
              text: '${l?.tr('login_no_account') ?? 'Pas encore de compte ?'} ',
              style: AppText.body(13.5, w: FontWeight.w700),
            ),
            TextSpan(
              text: l?.tr('login_web_signup_note') ?? "L'inscription se fait dans l'app mobile Mon Salon Pro.",
              style: AppText.body(13.5, c: AppColors.textMuted),
            ),
          ]),
          textAlign: TextAlign.center,
          style: const TextStyle(height: 1.5),
        ),
        const SizedBox(height: 12),
        Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: [
          _StoreBadge(
            icon: FontAwesomeIcons.apple,
            top: l?.tr('login_badge_appstore_top') ?? "Télécharger dans l'",
            name: 'App Store',
            url: _appStore,
          ),
          _StoreBadge(
            icon: FontAwesomeIcons.googlePlay,
            top: l?.tr('login_badge_play_top') ?? 'Disponible sur',
            name: 'Google Play',
            url: _playStore,
          ),
        ]),
      ]),
    );
  }
}

class _StoreBadge extends StatelessWidget {
  const _StoreBadge({required this.icon, required this.top, required this.name, required this.url});
  final FaIconData icon;
  final String top, name, url;

  @override
  Widget build(BuildContext context) => Material(
        color: const Color(0xFF111410),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
          child: Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              FaIcon(icon, size: 18, color: Colors.white),
              const SizedBox(width: 8),
              Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(top, style: AppText.body(9, w: FontWeight.w600, c: Colors.white)),
                Text(name, style: AppText.body(14, w: FontWeight.w800, c: Colors.white).copyWith(height: 1.1)),
              ]),
            ]),
          ),
        ),
      );
}
