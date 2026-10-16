import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';
import '../../utils/tablet_helper.dart';
import 'ui.dart';

/// Web dashboard building blocks (Claude Design « Mon Salon Pro web »).
/// Used only when [isWideLayout] is true; phone / tablet layouts are
/// unchanged.

/// Large-screen dashboard layout: sidebar shell + mouse (window ≥ 1100 px).
bool isWideLayout(BuildContext context) =>
    isTablet(context) && MediaQuery.sizeOf(context).width >= 1100;

/// Screen header of the dashboard: Playfair 28 title, optional subtitle,
/// optional back arrow (sub-screens), actions on the end side.
class DeskHeader extends StatelessWidget {
  const DeskHeader(this.title, {super.key, this.subtitle, this.onBack, this.actions = const []});
  final String title;
  final String? subtitle;
  final VoidCallback? onBack;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 64),
        child: Row(children: [
          if (onBack != null) ...[
            RoundIconButton(icon: Icons.chevron_left_rounded, onTap: onBack),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(title, style: AppText.title(28), maxLines: 1, overflow: TextOverflow.ellipsis),
              if (subtitle != null)
                Text(subtitle!, style: AppText.body(13, w: FontWeight.w600, c: AppColors.textMuted)),
            ]),
          ),
          for (final a in actions) Padding(padding: const EdgeInsetsDirectional.only(start: 8), child: a),
        ]),
      );
}

/// Page frame: padding 28 / 20, content centered with a max width
/// (1280 tables & grids, 860 settings, 720 text).
class DeskPage extends StatelessWidget {
  const DeskPage({super.key, required this.child, this.maxWidth = 1280, this.scroll = true});
  final Widget child;
  final double maxWidth;

  /// false when the child manages its own scrolling (tables, master-detail):
  /// it then gets the full height.
  final bool scroll;

  @override
  Widget build(BuildContext context) {
    final inner = Center(
      child: ConstrainedBox(constraints: BoxConstraints(maxWidth: maxWidth), child: child),
    );
    if (!scroll) {
      return Padding(padding: const EdgeInsets.fromLTRB(28, 20, 28, 24), child: inner);
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(28, 20, 28, 40),
      child: Align(alignment: Alignment.topCenter, child: ConstrainedBox(constraints: BoxConstraints(maxWidth: maxWidth), child: child)),
    );
  }
}

/// One table column: header label + flex.
class DeskCol {
  const DeskCol(this.label, {this.flex = 10, this.alignEnd = false});
  final String label;
  final int flex;
  final bool alignEnd;
}

/// White table card: sticky header row, 56 px rows, beige hover, green
/// start border on the selected row. [cells] returns one widget per column.
/// [shrinkWrap] true = rows laid out inline (inside a scrolling page);
/// false = the table fills its parent and scrolls its rows.
class DeskTable<T> extends StatelessWidget {
  const DeskTable({
    super.key,
    required this.columns,
    required this.rows,
    required this.cells,
    this.onTap,
    this.selected,
    this.shrinkWrap = false,
    this.trailing,
    this.trailingWidth = 96,
  });

  final List<DeskCol> columns;
  final List<T> rows;
  final List<Widget> Function(T row) cells;
  final void Function(T row)? onTap;
  final bool Function(T row)? selected;
  final bool shrinkWrap;

  /// Optional row actions (icons / ⋯ menu) after the last column.
  final Widget Function(T row)? trailing;

  /// Width reserved for [trailing] (48 for a single ⋯ menu).
  final double trailingWidth;

  Widget _header() => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(children: [
          for (final c in columns)
            Expanded(
              flex: c.flex,
              child: Text(
                c.label.toUpperCase(),
                textAlign: c.alignEnd ? TextAlign.end : TextAlign.start,
                style: AppText.body(11, w: FontWeight.w700, c: AppColors.textMuted).copyWith(letterSpacing: .8),
              ),
            ),
          if (trailing != null) SizedBox(width: trailingWidth),
        ]),
      );

  Widget _row(T r) {
    final on = selected?.call(r) ?? false;
    final cs = cells(r);
    return Material(
      color: on ? AppColors.greenSoft : Colors.white,
      child: InkWell(
        onTap: onTap == null ? null : () => onTap!(r),
        hoverColor: AppColors.beige,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            border: BorderDirectional(start: BorderSide(color: on ? AppColors.green : Colors.transparent, width: 3)),
          ),
          child: Row(children: [
            for (var i = 0; i < columns.length; i++)
              Expanded(
                flex: columns[i].flex,
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(end: 10),
                  child: Align(
                    alignment: columns[i].alignEnd ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
                    child: i < cs.length ? cs[i] : const SizedBox.shrink(),
                  ),
                ),
              ),
            if (trailing != null)
              SizedBox(width: trailingWidth, child: Align(alignment: AlignmentDirectional.centerEnd, child: trailing!(r))),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final body = shrinkWrap
        ? Column(children: [
            for (var i = 0; i < rows.length; i++) ...[
              if (i > 0) const Divider(height: 1, color: AppColors.divider),
              _row(rows[i]),
            ],
          ])
        : Expanded(
            child: ListView.separated(
              itemCount: rows.length,
              separatorBuilder: (_, __) => const Divider(height: 1, color: AppColors.divider),
              itemBuilder: (_, i) => _row(rows[i]),
            ),
          );
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.card),
        boxShadow: AppShadows.card,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(mainAxisSize: shrinkWrap ? MainAxisSize.min : MainAxisSize.max, children: [
        _header(),
        const Divider(height: 1, color: AppColors.divider),
        body,
      ]),
    );
  }
}

/// Two-line table cell (bold top, muted bottom).
class DeskCell2 extends StatelessWidget {
  const DeskCell2(this.top, [this.bottom, this.bottomColor]) : super(key: null);
  final String top;
  final String? bottom;
  final Color? bottomColor;
  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(top, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.body(13.5, w: FontWeight.w700)),
          if (bottom != null && bottom!.isNotEmpty)
            Text(bottom!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.body(12, w: FontWeight.w600, c: bottomColor ?? AppColors.textMuted)),
        ],
      );
}

/// White side panel (detail of the selected row) with an optional close
/// button. Width 480 for client / member fiches, 440 for appointments.
class DeskPanel extends StatelessWidget {
  const DeskPanel({super.key, required this.child, this.width = 480, this.onClose, this.padding = const EdgeInsets.fromLTRB(22, 22, 22, 28)});
  final Widget child;
  final double width;
  final VoidCallback? onClose;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: width,
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(AppRadius.card),
            boxShadow: AppShadows.card,
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(children: [
            Positioned.fill(child: SingleChildScrollView(padding: padding, child: child)),
            if (onClose != null)
              PositionedDirectional(
                top: 14,
                end: 14,
                child: RoundIconButton(icon: Icons.close_rounded, bg: AppColors.beige, size: 36, onTap: onClose),
              ),
          ]),
        ),
      );
}

/// Placeholder of an empty side panel (nothing selected).
class DeskPanelEmpty extends StatelessWidget {
  const DeskPanelEmpty({super.key, required this.icon, required this.title, this.text, this.width = 480});
  final IconData icon;
  final String title;
  final String? text;
  final double width;
  @override
  Widget build(BuildContext context) => SizedBox(
        width: width,
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(AppRadius.card),
            boxShadow: AppShadows.card,
          ),
          child: Center(child: EmptyState(icon: icon, title: title, text: text, boxed: false)),
        ),
      );
}
