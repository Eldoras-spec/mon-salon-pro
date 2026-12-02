import 'package:flutter/material.dart';

import '../services/app_localizations.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';

/// Content of the « Réservations en ligne » card on the Salon screen (Business):
/// shield icon, short title with an « i » button, one-line state, switch.
/// Tapping « i » opens a green bubble under the title with the full
/// explanation. Design: Claude Design option 1a (2026-12-02).
///
/// Only the content. The caller wraps it in the section card and its title.
class BookingVerificationContent extends StatefulWidget {
  const BookingVerificationContent({
    super.key,
    required this.value,
    required this.onChanged,
    this.saving = false,
  });

  final bool value;

  /// The switch is greyed out while the new value is being saved.
  final bool saving;
  final ValueChanged<bool> onChanged;

  @override
  State<BookingVerificationContent> createState() => _BookingVerificationContentState();
}

class _BookingVerificationContentState extends State<BookingVerificationContent> {
  final GlobalKey _infoKey = GlobalKey();
  final GlobalKey _bubbleKey = GlobalKey();
  bool _open = false;
  double? _arrowStart;

  void _toggle() {
    setState(() => _open = !_open);
    if (_open) WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  /// Puts the bubble's arrow under the centre of the « i » button, in
  /// left-to-right as in right-to-left (Arabic).
  void _measure() {
    final info = _infoKey.currentContext?.findRenderObject() as RenderBox?;
    final bubble = _bubbleKey.currentContext?.findRenderObject() as RenderBox?;
    if (info == null || bubble == null || !info.attached || !bubble.attached) return;
    final cx = info.localToGlobal(info.size.center(Offset.zero)).dx;
    final left = bubble.localToGlobal(Offset.zero).dx;
    final dx = (cx - left - 7).clamp(12.0, bubble.size.width - 26);
    if (dx != _arrowStart && mounted) setState(() => _arrowStart = dx);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final on = widget.value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: AppColors.greenSoft, borderRadius: BorderRadius.circular(12)),
              child: const Icon(Icons.shield_outlined, size: 20, color: AppColors.green),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          l?.tr('booking_verif_title') ?? 'Vérification WhatsApp',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.body(15, w: FontWeight.w700, c: AppColors.greenDark),
                        ),
                      ),
                      const SizedBox(width: 2),
                      _InfoButton(key: _infoKey, open: _open, onTap: _toggle),
                    ],
                  ),
                  Text(
                    on
                        ? (l?.tr('booking_verif_state_on') ?? 'Code demandé aux inconnus')
                        : (l?.tr('booking_verif_state_off') ?? 'Aucun code demandé'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.body(12.5,
                        w: on ? FontWeight.w700 : FontWeight.w500, c: on ? AppColors.greenOk : AppColors.textMuted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Switch(
              value: on,
              activeThumbColor: AppColors.green,
              onChanged: widget.saving ? null : widget.onChanged,
            ),
          ],
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          alignment: Alignment.topCenter,
          child: _open
              ? Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Container(
                        key: _bubbleKey,
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                        decoration: BoxDecoration(color: AppColors.greenDark, borderRadius: BorderRadius.circular(16)),
                        child: Text(
                          l?.tr('booking_verif_desc') ??
                              'Quand un numéro inconnu réserve sur votre page, il reçoit un code WhatsApp à saisir pour confirmer. Les numéros déjà vérifiés ces 90 derniers jours ne reçoivent pas de code.',
                          style: AppText.body(13, c: AppColors.cream, h: 1.55),
                        ),
                      ),
                      // Positioned uses physical left: _measure() returns a physical offset.
                      Positioned(
                        top: -6,
                        left: _arrowStart ?? 24,
                        child: Transform.rotate(
                          angle: 0.785398,
                          child: Container(
                            width: 14,
                            height: 14,
                            decoration: BoxDecoration(color: AppColors.greenDark, borderRadius: BorderRadius.circular(3)),
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}

class _InfoButton extends StatelessWidget {
  const _InfoButton({super.key, required this.open, required this.onTap});
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: AppLocalizations.of(context)?.tr('booking_verif_info_a11y') ?? 'Plus d’informations',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 40,
          height: 40,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              width: 24,
              height: 24,
              decoration: BoxDecoration(shape: BoxShape.circle, color: open ? AppColors.greenDark : AppColors.beige),
              child: Icon(
                open ? Icons.close_rounded : Icons.info_outline_rounded,
                size: open ? 13 : 15,
                color: open ? AppColors.cream : AppColors.greenDark,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
