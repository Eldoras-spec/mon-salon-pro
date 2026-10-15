import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';
import 'ui.dart';

/// One sidebar destination.
class SidebarItem {
  const SidebarItem({
    required this.key,
    required this.label,
    required this.icon,
    required this.activeIcon,
    this.badge = 0,
  });
  final String key;
  final String label;
  final IconData icon, activeIcon;
  final int badge;
}

class SidebarSection {
  const SidebarSection(this.title, this.items);
  final String title;
  final List<SidebarItem> items;
}

/// Large-screen sidebar (web dashboard / tablet): 248 px with section titles,
/// or a 76 px icon rail with tooltips when [collapsed].
class AppSidebar extends StatelessWidget {
  const AppSidebar({
    super.key,
    required this.sections,
    required this.activeKey,
    required this.onSelect,
    required this.newLabel,
    required this.onNew,
    required this.footer,
    required this.collapsedFooter,
    this.collapsed = false,
  });

  final List<SidebarSection> sections;
  final String activeKey;
  final ValueChanged<String> onSelect;
  final String newLabel;
  final VoidCallback onNew;
  final Widget footer, collapsedFooter;
  final bool collapsed;

  static const double width = 248, railWidth = 76;

  Widget _logo() => ClipRRect(
        borderRadius: BorderRadius.circular(11),
        child: Image.asset('assets/icone.png', width: 36, height: 36),
      );

  @override
  Widget build(BuildContext context) {
    return Container(
      width: collapsed ? railWidth : width,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: BorderDirectional(end: BorderSide(color: AppColors.border)),
      ),
      child: SafeArea(
        right: false,
        child: collapsed ? _rail(context) : _full(context),
      ),
    );
  }

  Widget _full(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
            child: Row(children: [
              _logo(),
              const SizedBox(width: 10),
              Flexible(child: Text('Mon Salon', style: AppText.display(20), overflow: TextOverflow.ellipsis)),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: PrimaryButton(newLabel, icon: Icons.add_rounded, height: 50, onTap: onNew),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
              children: [
                for (final s in sections)
                  if (s.items.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(12, 14, 12, 6),
                      child: Text(s.title,
                          style: AppText.body(10.5, w: FontWeight.w700, c: AppColors.textDisabled)
                              .copyWith(letterSpacing: 1)),
                    ),
                    for (final it in s.items) _row(it),
                  ],
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.divider))),
            child: footer,
          ),
        ],
      );

  Widget _row(SidebarItem it) {
    final on = it.key == activeKey;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: on ? AppColors.greenLight : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          hoverColor: AppColors.beige,
          onTap: () => onSelect(it.key),
          child: SizedBox(
            height: 44,
            child: Row(children: [
              const SizedBox(width: 12),
              Icon(on ? it.activeIcon : it.icon, size: 21, color: on ? AppColors.green : AppColors.textMuted),
              const SizedBox(width: 12),
              Expanded(
                child: Text(it.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.body(14,
                        w: on ? FontWeight.w700 : FontWeight.w600,
                        c: on ? AppColors.greenDark : AppColors.greenDeep)),
              ),
              if (it.badge > 0)
                Container(
                  constraints: const BoxConstraints(minWidth: 20),
                  height: 20,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: AppColors.green, borderRadius: BorderRadius.circular(999)),
                  child: Text(it.badge > 99 ? '99+' : '${it.badge}',
                      style: AppText.body(11, w: FontWeight.w700, c: Colors.white)),
                ),
              const SizedBox(width: 12),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _rail(BuildContext context) => Column(
        children: [
          Padding(padding: const EdgeInsets.fromLTRB(0, 20, 0, 14), child: _logo()),
          Tooltip(
            message: newLabel,
            child: RoundIconButton(icon: Icons.add_rounded, bg: AppColors.green, fg: Colors.white, onTap: onNew),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 8),
              children: [
                for (final s in sections)
                  if (s.items.isNotEmpty) ...[
                    Center(
                      child: Container(
                          width: 28, height: 1, margin: const EdgeInsets.symmetric(vertical: 8), color: AppColors.divider),
                    ),
                    for (final it in s.items) _railItem(it),
                  ],
              ],
            ),
          ),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.divider))),
            child: collapsedFooter,
          ),
        ],
      );

  Widget _railItem(SidebarItem it) {
    final on = it.key == activeKey;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Center(
        child: Tooltip(
          message: it.label,
          preferBelow: false,
          child: Material(
            color: on ? AppColors.greenLight : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              hoverColor: AppColors.greenLight,
              onTap: () => onSelect(it.key),
              child: SizedBox(
                width: 44,
                height: 44,
                child: Stack(alignment: Alignment.center, children: [
                  Icon(on ? it.activeIcon : it.icon, size: 21, color: on ? AppColors.green : AppColors.textMuted),
                  if (it.badge > 0)
                    PositionedDirectional(
                      top: 7,
                      end: 7,
                      child: Container(
                          width: 8,
                          height: 8,
                          decoration: const BoxDecoration(color: AppColors.green, shape: BoxShape.circle)),
                    ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Round bell with a red dot when there is something unread.
class SidebarBell extends StatelessWidget {
  const SidebarBell({super.key, required this.unread, required this.onTap, required this.tooltip});
  final bool unread;
  final VoidCallback onTap;
  final String tooltip;
  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: Material(
          color: Colors.white,
          shape: const CircleBorder(side: BorderSide(color: AppColors.border)),
          child: InkWell(
            customBorder: const CircleBorder(),
            hoverColor: AppColors.beige,
            onTap: onTap,
            child: SizedBox(
              width: 44,
              height: 44,
              child: Stack(alignment: Alignment.center, children: [
                const Icon(Icons.notifications_none_rounded, size: 21, color: AppColors.greenDeep),
                if (unread)
                  PositionedDirectional(
                    top: 9,
                    end: 10,
                    child: Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                        color: AppColors.redDot,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2),
                      ),
                    ),
                  ),
              ]),
            ),
          ),
        ),
      );
}
