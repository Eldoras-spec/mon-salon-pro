import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../services/app_localizations.dart';
import '../widgets/ds/responsive.dart';
import '../widgets/ds/ui.dart';
import 'basic_registration_screen.dart';
import 'employee_login_screen.dart';
import 'login_screen.dart';

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key});

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  final _controller = PageController();
  int _currentPage = 0;

  static const _pageIcons = [
    Icons.store_rounded,
    Icons.calendar_month_rounded,
    Icons.trending_up_rounded,
  ];

  // Real app screens (demo salon) composed into phone mockups.
  static const _pageImages = [
    'assets/illustrations/welcome_agenda.webp',
    'assets/illustrations/welcome_booking.webp',
    'assets/illustrations/welcome_revenue.webp',
  ];

  static const _titleKeys = [
    'welcome_title_1',
    'welcome_title_2',
    'welcome_title_3',
  ];

  static const _descKeys = [
    'welcome_desc_1',
    'welcome_desc_2',
    'welcome_desc_3',
  ];

  static const _titleFallbacks = [
    'Votre salon, simplifie',
    'Agenda intelligent',
    'Suivez votre activite',
  ];

  static const _descFallbacks = [
    'Gerez vos rendez-vous, votre equipe et vos clients depuis une seule application.',
    'Vos clients reservent en ligne, vous recevez les demandes en temps reel et organisez votre planning facilement.',
    'Statistiques, finances, promotions — tout ce qu\'il faut pour developper votre salon.',
  ];

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _next() {
    if (_currentPage < _pageIcons.length - 1) {
      _controller.nextPage(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
    } else {
      _goToRegistration();
    }
  }

  void _goToRegistration() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const BasicRegistrationScreen(isClient: false),
      ),
    );
  }

  void _goToLogin() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const LoginScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final isLast = _currentPage == _pageIcons.length - 1;
    return Scaffold(
      backgroundColor: AppColors.cream,
      body: SafeArea(
        child: MaxWidth(
          width: 600,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
            child: Column(
              children: [
                // Pages
                Expanded(
                  child: PageView.builder(
                    controller: _controller,
                    itemCount: _pageIcons.length,
                    onPageChanged: (i) => setState(() => _currentPage = i),
                    itemBuilder: (_, i) => _buildPage(
                      icon: _pageIcons[i],
                      image: _pageImages[i],
                      title: l?.tr(_titleKeys[i]) ?? _titleFallbacks[i],
                      subtitle: l?.tr(_descKeys[i]) ?? _descFallbacks[i],
                    ),
                  ),
                ),

                // Dots
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(
                    _pageIcons.length,
                    (i) => GestureDetector(
                      onTap: () => _controller.animateToPage(
                        i,
                        duration: const Duration(milliseconds: 250),
                        curve: Curves.easeOut,
                      ),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        margin: const EdgeInsets.all(4),
                        width: _currentPage == i ? 24 : 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: _currentPage == i
                              ? AppColors.green
                              : AppColors.secondary300,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 22),

                // Buttons
                PrimaryButton(
                  isLast
                      ? (l?.tr('welcome_create_salon') ?? 'Créer mon salon')
                      : (l?.tr('welcome_next') ?? 'Suivant'),
                  onTap: _next,
                ),
                if (isLast) ...[
                  const SizedBox(height: 10),
                  OutlineButton(
                    l?.tr('welcome_i_am_employee') ?? 'Je suis un employé',
                    icon: Icons.badge_outlined,
                    height: 52,
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const EmployeeLoginScreen()),
                    ),
                  ),
                ],
                const SizedBox(height: 4),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: LinkText(
                    l?.tr('welcome_login') ?? 'Se connecter',
                    prefix: l?.tr('welcome_already_account') ?? 'Déjà un compte ?',
                    onTap: _goToLogin,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPage({
    required IconData icon,
    required String image,
    required String title,
    required String subtitle,
  }) {
    return Column(
      children: [
        Expanded(child: _IllustrationSlot(icon: icon, image: image)),
        const SizedBox(height: 22),
        Text(
          title,
          textAlign: TextAlign.center,
          style: AppText.title(30),
        ),
        const SizedBox(height: 10),
        Text(
          subtitle,
          textAlign: TextAlign.center,
          style: AppText.body(15, c: AppColors.textMuted, h: 1.5),
        ),
        const SizedBox(height: 20),
      ],
    );
  }
}

/// Illustration area of a welcome slide.
///
/// TODO(redesign): replace with the real illustration (emulator screenshot
/// with demo data) once produced — one per slide (agenda, online booking,
/// revenue tracking). Until then, a soft placeholder with the slide icon.
class _IllustrationSlot extends StatelessWidget {
  const _IllustrationSlot({required this.icon, required this.image});
  final IconData icon;
  final String image;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final badge = (c.biggest.shortestSide * .45).clamp(72.0, 140.0);
        return Container(
          width: double.infinity,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [AppColors.greenSoft, AppColors.beige],
            ),
            border: Border.all(color: AppColors.greenLight),
          ),
          alignment: Alignment.center,
          padding: const EdgeInsets.fromLTRB(12, 16, 12, 0),
          child: Image.asset(
            image,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => Container(
              width: badge,
              height: badge,
              decoration: const BoxDecoration(
                color: AppColors.white,
                shape: BoxShape.circle,
                boxShadow: AppShadows.card,
              ),
              child: Icon(icon, size: badge * .44, color: AppColors.green),
            ),
          ),
        );
      },
    );
  }
}
