import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/app_colors.dart';
import '../../theme/app_theme.dart';
import '../../services/app_localizations.dart';
import '../../utils/tablet_helper.dart';

/// ---------- Conteneurs ----------

class AppCard extends StatelessWidget {
  const AppCard({super.key, required this.child, this.padding = const EdgeInsets.all(16), this.color = AppColors.white, this.onTap, this.border, this.radius = AppRadius.card});
  final Widget child;
  final EdgeInsets padding;
  final Color color;
  final VoidCallback? onTap;
  final Color? border;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final box = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(radius),
        boxShadow: color == AppColors.white && border == null ? AppShadows.card : null,
        border: border != null ? Border.all(color: border!, width: 2) : null,
      ),
      child: child,
    );
    if (onTap == null) return box;
    return Material(color: Colors.transparent, child: InkWell(borderRadius: BorderRadius.circular(radius), onTap: onTap, child: box));
  }
}

class HeroCard extends StatelessWidget {
  const HeroCard({super.key, required this.child, this.padding = const EdgeInsets.all(20)});
  final Widget child;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => Container(
        padding: padding,
        decoration: BoxDecoration(color: AppColors.greenDark, borderRadius: BorderRadius.circular(AppRadius.hero), boxShadow: AppShadows.hero),
        child: DefaultTextStyle.merge(style: const TextStyle(color: AppColors.cream), child: child),
      );
}

/// Colonne de cartes séparées par des filets.
class DividedList extends StatelessWidget {
  const DividedList({super.key, required this.children, this.padding = EdgeInsets.zero});
  final List<Widget> children;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => AppCard(
        padding: padding,
        child: Column(children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const Divider(height: 1, thickness: 1, color: AppColors.divider),
            children[i],
          ]
        ]),
      );
}

/// ---------- Texte ----------

class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key, this.trailing, this.count});
  final String text;
  final Widget? trailing;
  final int? count;
  @override
  Widget build(BuildContext context) => SizedBox(
        height: 32,
        child: Row(children: [
          Text(text.toUpperCase(), style: AppText.label()),
          if (count != null) ...[const SizedBox(width: 8), CountBadge(count!)],
          const Spacer(),
          if (trailing != null) trailing!,
        ]),
      );
}

class ScreenTitle extends StatelessWidget {
  const ScreenTitle(this.title, {super.key, this.subtitle, this.onBack, this.actions = const []});
  final String title;
  final String? subtitle;
  final VoidCallback? onBack;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) => Row(children: [
        if (onBack != null) ...[RoundIconButton(icon: Icons.chevron_left_rounded, onTap: onBack), const SizedBox(width: 12)],
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(title, style: AppText.title(26), maxLines: 1, overflow: TextOverflow.ellipsis),
            if (subtitle != null) Text(subtitle!, style: AppText.body(13, w: FontWeight.w600, c: AppColors.textMuted)),
          ]),
        ),
        for (final a in actions) Padding(padding: const EdgeInsets.only(left: 8), child: a),
      ]);
}

/// ---------- Pastilles ----------

class Pill extends StatelessWidget {
  const Pill(this.text, {super.key, this.bg = AppColors.beige, this.fg = AppColors.greenDeep, this.icon, this.dot = false, this.height = 24});
  final String text;
  final Color bg, fg;
  final IconData? icon;
  final bool dot;
  final double height;
  @override
  Widget build(BuildContext context) => Container(
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 9),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(AppRadius.pill)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (dot) ...[Container(width: 6, height: 6, decoration: BoxDecoration(color: fg, shape: BoxShape.circle)), const SizedBox(width: 5)],
          if (icon != null) ...[Icon(icon, size: 12, color: fg), const SizedBox(width: 4)],
          Text(text, style: AppText.body(11.5, w: FontWeight.w700, c: fg)),
        ]),
      );
}

class CountBadge extends StatelessWidget {
  const CountBadge(this.n, {super.key, this.bg = AppColors.greenDark, this.fg = AppColors.cream});
  final int n;
  final Color bg, fg;
  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minWidth: 22),
        height: 22,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        alignment: Alignment.center,
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(11)),
        child: Text('$n', style: AppText.body(11.5, w: FontWeight.w700, c: fg)),
      );
}

class NotifDot extends StatelessWidget {
  const NotifDot({super.key, required this.child, required this.count});
  final Widget child;
  final int count;
  @override
  Widget build(BuildContext context) => Stack(clipBehavior: Clip.none, children: [
        child,
        if (count > 0)
          Positioned(
            top: -3,
            right: -3,
            child: Container(
              constraints: const BoxConstraints(minWidth: 19),
              height: 19,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              alignment: Alignment.center,
              decoration: BoxDecoration(color: AppColors.redDot, borderRadius: BorderRadius.circular(10), border: Border.all(color: AppColors.cream, width: 2)),
              child: Text('$count', style: AppText.body(10, w: FontWeight.w800, c: Colors.white)),
            ),
          ),
      ]);
}

/// ---------- Avatars ----------

class Avatar extends StatelessWidget {
  const Avatar(this.name, {super.key, this.size = 44, this.tone, this.ring = false, this.serif = false, this.initials});
  final String name;
  final double size;
  final (Color, Color)? tone;
  final bool ring, serif;
  final String? initials;

  static String initialsOf(String n) => n.trim().split(RegExp(r'\s+')).map((w) => w.isEmpty ? '' : w[0]).take(2).join().toUpperCase();

  @override
  Widget build(BuildContext context) {
    final t = tone ?? AppColors.toneFor(name);
    final txt = initials ?? initialsOf(name);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: t.$1,
        shape: BoxShape.circle,
        boxShadow: ring ? const [BoxShadow(color: AppColors.cream, spreadRadius: 3), BoxShadow(color: AppColors.green, spreadRadius: 4.5)] : null,
      ),
      child: Text(txt, style: serif ? AppText.display(size * .36, w: FontWeight.w700, c: t.$2) : AppText.body(size * .32, w: FontWeight.w700, c: t.$2)),
    );
  }
}

class IconTile extends StatelessWidget {
  const IconTile(this.icon, {super.key, this.bg = AppColors.beige, this.fg = AppColors.greenDeep, this.size = 38, this.radius = 12});
  final IconData icon;
  final Color bg, fg;
  final double size, radius;
  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(radius)),
        child: Icon(icon, size: size * .47, color: fg),
      );
}

/// ---------- Boutons ----------

class PrimaryButton extends StatelessWidget {
  const PrimaryButton(this.label, {super.key, this.onTap, this.icon, this.color = AppColors.green, this.height = 54, this.expand = true});
  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final Color color;
  final double height;
  final bool expand;
  @override
  Widget build(BuildContext context) => _Btn(
        label: label, icon: icon, onTap: onTap, bg: color, fg: Colors.white, height: height, expand: expand,
        shadow: color == AppColors.green ? AppShadows.cta : null,
      );
}

class SoftButton extends StatelessWidget {
  const SoftButton(this.label, {super.key, this.onTap, this.icon, this.bg = AppColors.beige, this.fg = AppColors.greenDeep, this.iconColor, this.height = 48, this.expand = true});
  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final Color bg, fg;
  final Color? iconColor;
  final double height;
  final bool expand;
  @override
  Widget build(BuildContext context) => _Btn(label: label, icon: icon, onTap: onTap, bg: bg, fg: fg, iconColor: iconColor, height: height, expand: expand);
}

class DangerButton extends StatelessWidget {
  const DangerButton(this.label, {super.key, this.onTap, this.icon, this.height = 48, this.expand = true});
  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final double height;
  final bool expand;
  @override
  Widget build(BuildContext context) => _Btn(label: label, icon: icon, onTap: onTap, bg: AppColors.redBg, fg: AppColors.redFg, height: height, expand: expand);
}

class OutlineButton extends StatelessWidget {
  const OutlineButton(this.label, {super.key, this.onTap, this.icon, this.height = 48});
  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final double height;
  @override
  Widget build(BuildContext context) => _Btn(label: label, icon: icon, onTap: onTap, bg: Colors.white, fg: AppColors.green, height: height, outline: true);
}

class _Btn extends StatelessWidget {
  const _Btn({required this.label, this.icon, this.onTap, required this.bg, required this.fg, this.iconColor, this.height = 48, this.expand = true, this.shadow, this.outline = false});
  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final Color bg, fg;
  final Color? iconColor;
  final double height;
  final bool expand, outline;
  final List<BoxShadow>? shadow;
  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(height / 2);
    return Container(
      width: expand ? double.infinity : null,
      height: height,
      decoration: BoxDecoration(color: bg, borderRadius: r, boxShadow: shadow, border: outline ? Border.all(color: fg, width: 1.5) : null),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: r,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
              if (icon != null) ...[Icon(icon, size: 18, color: iconColor ?? fg), const SizedBox(width: 8)],
              // Flexible needs bounded width: a non-expanded button placed in
              // a Row gets unbounded constraints and would throw.
              if (expand)
                Flexible(child: Text(label, overflow: TextOverflow.ellipsis, style: AppText.body(height >= 52 ? 15.5 : 14, w: FontWeight.w700, c: fg)))
              else
                Text(label, maxLines: 1, style: AppText.body(height >= 52 ? 15.5 : 14, w: FontWeight.w700, c: fg)),
            ]),
          ),
        ),
      ),
    );
  }
}

class RoundIconButton extends StatelessWidget {
  const RoundIconButton({super.key, required this.icon, this.onTap, this.bg = AppColors.white, this.fg = AppColors.greenDeep, this.size = 44, this.badge = 0});
  final IconData icon;
  final VoidCallback? onTap;
  final Color bg, fg;
  final double size;
  final int badge;
  @override
  Widget build(BuildContext context) {
    final btn = Material(
      color: bg,
      shape: const CircleBorder(),
      elevation: 0,
      shadowColor: Colors.transparent,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: bg == AppColors.white ? AppShadows.card : (bg == AppColors.green ? AppShadows.cta : null)),
          child: Icon(icon, size: size * .45, color: fg),
        ),
      ),
    );
    return badge > 0 ? NotifDot(count: badge, child: btn) : btn;
  }
}

class LinkText extends StatelessWidget {
  const LinkText(this.text, {super.key, this.onTap, this.color = AppColors.green, this.prefix});
  final String text;
  final String? prefix;
  final VoidCallback? onTap;
  final Color color;
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: AppSpace.minTouch),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (prefix != null) ...[Text(prefix!, style: AppText.muted(14)), const SizedBox(width: 6)],
            Text(text, style: AppText.body(14, w: FontWeight.w700, c: color)),
          ]),
        ),
      );
}

/// ---------- Contrôles ----------

class ChipRow extends StatelessWidget {
  const ChipRow({super.key, required this.items, required this.selected, required this.onSelect, this.scroll = true, this.multi});
  final List<String> items;
  final int selected;
  final ValueChanged<int> onSelect;
  final bool scroll;
  final Set<int>? multi;
  @override
  Widget build(BuildContext context) {
    final chips = [
      for (var i = 0; i < items.length; i++)
        Padding(
          padding: const EdgeInsets.only(right: 8, bottom: 8),
          child: AppChip(items[i], active: multi?.contains(i) ?? i == selected, onTap: () => onSelect(i)),
        )
    ];
    // Mouse + wide window (web dashboard): wrap instead of a horizontal
    // scroll that a mouse can't easily drag.
    if (!scroll || (kIsWeb && MediaQuery.sizeOf(context).width >= 1100)) return Wrap(children: chips);
    return SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: chips));
  }
}

class AppChip extends StatelessWidget {
  const AppChip(this.label, {super.key, this.active = false, this.onTap, this.leading});
  final String label;
  final bool active;
  final VoidCallback? onTap;
  final Widget? leading;
  @override
  Widget build(BuildContext context) => Material(
        color: active ? AppColors.greenDark : Colors.white,
        shape: StadiumBorder(side: active ? BorderSide.none : const BorderSide(color: AppColors.border)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Container(
            height: 38,
            padding: EdgeInsets.only(left: leading != null ? 5 : 14, right: 14),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (leading != null) ...[leading!, const SizedBox(width: 8)],
              Text(label, style: AppText.body(13, w: FontWeight.w700, c: active ? AppColors.cream : AppColors.greenDeep)),
            ]),
          ),
        ),
      );
}

class Segmented extends StatelessWidget {
  const Segmented({super.key, required this.items, required this.selected, required this.onSelect, this.bg = AppColors.beigeDark, this.height = 40});
  final List<String> items;
  final int selected;
  final ValueChanged<int> onSelect;
  final Color bg;
  final double height;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(24)),
        child: Row(children: [
          for (var i = 0; i < items.length; i++)
            Expanded(
              child: GestureDetector(
                onTap: () => onSelect(i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  height: height,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: i == selected ? Colors.white : Colors.transparent,
                    borderRadius: BorderRadius.circular(height / 2),
                    boxShadow: i == selected ? const [BoxShadow(color: Color(0x1F2E3A28), blurRadius: 3, offset: Offset(0, 1))] : null,
                  ),
                  child: Text(items[i], textAlign: TextAlign.center, style: AppText.body(13.5, w: FontWeight.w700, c: i == selected ? AppColors.greenDeep : AppColors.textMuted)),
                ),
              ),
            ),
        ]),
      );
}

class AppToggle extends StatelessWidget {
  const AppToggle({super.key, required this.value, required this.onChanged, this.activeColor = AppColors.green});
  final bool value;
  final ValueChanged<bool> onChanged;
  final Color activeColor;
  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: () => onChanged(!value),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: 50,
          height: 30,
          padding: const EdgeInsets.all(3),
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          decoration: BoxDecoration(color: value ? activeColor : const Color(0xFFDCD5C9), borderRadius: BorderRadius.circular(15)),
          child: Container(width: 24, height: 24, decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle, boxShadow: [BoxShadow(color: Color(0x33000000), blurRadius: 3, offset: Offset(0, 1))])),
        ),
      );
}

class AppCheckbox extends StatelessWidget {
  const AppCheckbox({super.key, required this.value, required this.onChanged, required this.label});
  final bool value;
  final ValueChanged<bool> onChanged;
  final Widget label;
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: () => onChanged(!value),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: AppSpace.minTouch),
          child: Row(children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              width: 22,
              height: 22,
              decoration: BoxDecoration(color: value ? AppColors.green : Colors.white, borderRadius: BorderRadius.circular(7), border: value ? null : Border.all(color: const Color(0xFFCFC8BB), width: 1.5)),
              child: value ? const Icon(Icons.check_rounded, size: 15, color: Colors.white) : null,
            ),
            const SizedBox(width: 10),
            Flexible(child: label),
          ]),
        ),
      );
}

class FieldLabel extends StatelessWidget {
  const FieldLabel(this.text, {super.key, this.required = false, this.trailing});
  final String text;
  final bool required;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(children: [
          Text(text, style: AppText.body(13, w: FontWeight.w700)),
          if (required) Text(' *', style: AppText.body(13, w: FontWeight.w700, c: AppColors.redFg)),
          const Spacer(),
          if (trailing != null) trailing!,
        ]),
      );
}

class AppField extends StatelessWidget {
  const AppField({super.key, this.label, this.required = false, this.hint, this.initial, this.icon, this.suffix, this.obscure = false, this.controller, this.onChanged, this.keyboard, this.maxLines = 1, this.trailingLabel, this.fill = Colors.white});
  final String? label, hint, initial;
  final bool required, obscure;
  final IconData? icon;
  final Widget? suffix, trailingLabel;
  final TextEditingController? controller;
  final ValueChanged<String>? onChanged;
  final TextInputType? keyboard;
  final int maxLines;
  final Color fill;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if (label != null) FieldLabel(label!, required: required, trailing: trailingLabel),
        TextFormField(
 inputFormatters: [LengthLimitingTextInputFormatter(2000)],
          controller: controller,
          initialValue: controller == null ? initial : null,
          obscureText: obscure,
          onChanged: onChanged,
          keyboardType: keyboard,
          maxLines: obscure ? 1 : maxLines,
          style: AppText.body(14.5, w: FontWeight.w600),
          decoration: InputDecoration(
            hintText: hint,
            fillColor: fill,
            prefixIcon: icon != null ? Icon(icon, size: 18, color: AppColors.textMuted) : null,
            suffixIcon: suffix,
          ),
        ),
      ]);
}

/// Faux champ de sélection (liste déroulante).
class SelectBox extends StatelessWidget {
  const SelectBox({super.key, required this.value, this.label, this.icon, this.onTap, this.trailingLabel, this.fill = Colors.white});
  final String value;
  final String? label;
  final IconData? icon;
  final VoidCallback? onTap;
  final Widget? trailingLabel;
  final Color fill;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if (label != null) FieldLabel(label!, trailing: trailingLabel),
        InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.field),
          child: Container(
            height: 52,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(AppRadius.field), border: Border.all(color: AppColors.border)),
            child: Row(children: [
              if (icon != null) ...[Icon(icon, size: 18, color: AppColors.green), const SizedBox(width: 10)],
              Expanded(child: Text(value, overflow: TextOverflow.ellipsis, style: AppText.body(14.5, w: FontWeight.w600))),
              const Icon(Icons.keyboard_arrow_down_rounded, color: AppColors.textMuted),
            ]),
          ),
        ),
      ]);
}

class PhoneField extends StatelessWidget {
  const PhoneField({super.key, this.label = 'WhatsApp', this.required = true, this.initial, this.trailingLabel});
  final String label;
  final bool required;
  final String? initial;
  final Widget? trailingLabel;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        FieldLabel(label, required: required, trailing: trailingLabel),
        Row(children: [
          Container(
            height: 52,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(AppRadius.field), border: Border.all(color: AppColors.border)),
            child: Row(children: [Text('MA +212', style: AppText.body(14.5, w: FontWeight.w600)), const Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: AppColors.textMuted)]),
          ),
          const SizedBox(width: 8),
          Expanded(child: AppField(initial: initial, hint: '6 XX XX XX XX', keyboard: TextInputType.phone)),
        ]),
      ]);
}

/// ---------- Lignes ----------

class KvRow extends StatelessWidget {
  const KvRow(this.label, this.value, {super.key});
  final String label;
  final String value;
  // En arabe, « +212617890048 » s'affichait « 212617890048+ » : une valeur
  // qui commence par + ou un chiffre est isolée en gauche-à-droite.
  static final _ltrStart = RegExp(r'^[+0-9]');
  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 46),
        child: Row(children: [
          Text(label, style: AppText.body(13.5, w: FontWeight.w600, c: AppColors.textMuted)),
          const SizedBox(width: 12),
          Expanded(child: Text(_ltrStart.hasMatch(value) ? '\u2066$value\u2069' : value, textAlign: TextAlign.right, style: AppText.body(14, w: FontWeight.w700))),
        ]),
      );
}

class ListRow extends StatelessWidget {
  const ListRow({super.key, this.leading, required this.title, this.subtitle, this.trailing, this.onTap, this.chevron = false, this.titleColor, this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 8), this.minHeight = 58});
  final Widget? leading;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool chevron;
  final Color? titleColor;
  final EdgeInsets padding;
  final double minHeight;
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: minHeight),
          child: Padding(
            padding: padding,
            child: Row(children: [
              if (leading != null) ...[leading!, const SizedBox(width: 12)],
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(title, style: AppText.body(14.5, w: FontWeight.w700, c: titleColor ?? AppColors.greenDeep)),
                  if (subtitle != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text(subtitle!, style: AppText.muted(12.5))),
                ]),
              ),
              if (trailing != null) ...[const SizedBox(width: 8), trailing!],
              if (chevron) const Padding(padding: EdgeInsets.only(left: 6), child: Icon(Icons.chevron_right_rounded, size: 20, color: AppColors.textMuted)),
            ]),
          ),
        ),
      );
}

class DateBox extends StatelessWidget {
  const DateBox(this.day, this.month, {super.key});
  final String day, month;
  @override
  Widget build(BuildContext context) => Container(
        width: 44,
        height: 48,
        decoration: BoxDecoration(color: AppColors.beige, borderRadius: BorderRadius.circular(14)),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Text(day, style: AppText.body(16, w: FontWeight.w800, h: 1)),
          Text(month, style: AppText.body(10.5, w: FontWeight.w700, c: AppColors.textMuted)),
        ]),
      );
}

class StatTile extends StatelessWidget {
  const StatTile({super.key, required this.value, required this.label, this.icon, this.iconBg = AppColors.greenSoft, this.iconFg = AppColors.green, this.valueColor, this.flat = false});
  final String value, label;
  final IconData? icon;
  final Color iconBg, iconFg;
  final Color? valueColor;
  final bool flat;
  @override
  Widget build(BuildContext context) => AppCard(
        color: flat ? AppColors.cream : AppColors.white,
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (icon != null) ...[IconTile(icon!, bg: iconBg, fg: iconFg, size: 32, radius: 16), const SizedBox(height: 10)],
          Text(value, style: AppText.display(24, c: valueColor ?? AppColors.greenDeep)),
          const SizedBox(height: 4),
          Text(label, style: AppText.body(12, w: FontWeight.w600, c: AppColors.textMuted)),
        ]),
      );
}

class ProgressBar extends StatelessWidget {
  const ProgressBar(this.value, {super.key, this.color = AppColors.green, this.height = 8, this.bg = const Color(0xFFEFEAE1)});
  final double value;
  final Color color, bg;
  final double height;
  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(height),
        child: LinearProgressIndicator(value: value.clamp(0, 1), minHeight: height, color: color, backgroundColor: bg),
      );
}

class StepProgress extends StatelessWidget {
  const StepProgress({super.key, required this.step, this.total = 6, this.onBack});
  final int step, total;
  final VoidCallback? onBack;
  @override
  Widget build(BuildContext context) => Row(children: [
        RoundIconButton(icon: Icons.chevron_left_rounded, onTap: onBack ?? () => Navigator.maybePop(context)),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text((AppLocalizations.of(context)?.tr('common_step_of') ?? 'Étape {step} sur {total}').replaceAll('{step}', '$step').replaceAll('{total}', '$total'), style: AppText.body(12.5, w: FontWeight.w700, c: AppColors.green)),
            const SizedBox(height: 6),
            Row(children: [
              for (var i = 1; i <= total; i++)
                Expanded(child: Container(height: 5, margin: EdgeInsets.only(right: i < total ? 4 : 0), decoration: BoxDecoration(color: i <= step ? AppColors.green : AppColors.border, borderRadius: BorderRadius.circular(3)))),
            ]),
          ]),
        ),
      ]);
}

/// Emplacement d'image (à remplacer par Image.network / Image.file).
class ImageSlot extends StatelessWidget {
  const ImageSlot({super.key, required this.label, this.radius = 16, this.video = false, this.aspect});
  final String label;
  final double radius;
  final bool video;
  final double? aspect;
  @override
  Widget build(BuildContext context) {
    final box = ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Container(
        color: const Color(0xFFEFE3DA),
        child: Stack(fit: StackFit.expand, children: [
          const Center(child: Icon(Icons.image_outlined, color: Color(0xFFB9A799), size: 26)),
          Positioned(left: 8, bottom: 6, child: Text(label, style: AppText.body(10, w: FontWeight.w600, c: const Color(0xFF7A6355)))),
          if (video)
            Center(child: Container(width: 36, height: 36, decoration: const BoxDecoration(color: Color(0x731F241C), shape: BoxShape.circle), child: const Icon(Icons.play_arrow_rounded, color: Colors.white))),
        ]),
      ),
    );
    return aspect != null ? AspectRatio(aspectRatio: aspect!, child: box) : box;
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.text, this.boxed = true});
  final IconData icon;
  final String title;
  final String? text;
  final bool boxed;
  @override
  Widget build(BuildContext context) {
    final c = Padding(
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 64, height: 64, decoration: const BoxDecoration(color: AppColors.greenSoft, shape: BoxShape.circle), child: Icon(icon, color: AppColors.green, size: 28)),
        const SizedBox(height: 12),
        Text(title, textAlign: TextAlign.center, style: boxed ? AppText.body(15.5, w: FontWeight.w700) : AppText.title(22)),
        if (text != null) ...[const SizedBox(height: 6), Text(text!, textAlign: TextAlign.center, style: AppText.muted(13.5))],
      ]),
    );
    return boxed ? AppCard(padding: EdgeInsets.zero, child: SizedBox(width: double.infinity, child: c)) : Center(child: c);
  }
}

class InfoBox extends StatelessWidget {
  const InfoBox({super.key, required this.text, this.icon = Icons.info_outline_rounded, this.bg = AppColors.beige, this.fg = AppColors.green, this.title});
  final String text;
  final String? title;
  final IconData icon;
  final Color bg, fg;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(16)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 17, color: fg),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (title != null) Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(title!, style: AppText.body(14, w: FontWeight.w700))),
              Text(text, style: AppText.body(13, h: 1.45)),
            ]),
          ),
        ]),
      );
}

/// ---------- Feuilles et boîtes de dialogue ----------

/// Ouvre une bottom sheet sur téléphone, une boîte de dialogue centrée (max 600 px) sur tablette.
Future<T?> showAdaptiveSheet<T>(BuildContext context, {required String title, required Widget Function(BuildContext) builder, double heightFactor = .92}) {
  final tablet = isTablet(context);
  if (tablet) {
    return showDialog<T>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600, maxHeight: 760),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(26, 22, 26, 24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              _SheetHeader(title: title),
              const SizedBox(height: 14),
              Flexible(child: SingleChildScrollView(child: builder(ctx))),
            ]),
          ),
        ),
      ),
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => FractionallySizedBox(
      heightFactor: heightFactor,
      child: Padding(
        // Marge du haut : le titre et le bouton X ne doivent pas toucher le bord arrondi de la feuille.
        padding: EdgeInsets.fromLTRB(22, 22, 22, 24 + MediaQuery.viewInsetsOf(ctx).bottom),
        child: Column(children: [
          _SheetHeader(title: title),
          const SizedBox(height: 14),
          Expanded(child: SingleChildScrollView(child: builder(ctx))),
        ]),
      ),
    ),
  );
}

/// Bottom sheet à hauteur libre (contenu court).
Future<T?> showContentSheet<T>(BuildContext context, {String? title, required Widget child}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.fromLTRB(22, title != null ? 22 : 0, 22, 28),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (title != null) ...[_SheetHeader(title: title), const SizedBox(height: 14)],
        child,
      ]),
    ),
  );
}

class _SheetHeader extends StatelessWidget {
  const _SheetHeader({required this.title});
  final String title;
  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(child: Text(title, style: AppText.title(23))),
        RoundIconButton(icon: Icons.close_rounded, bg: AppColors.beige, size: 40, onTap: () => Navigator.pop(context)),
      ]);
}

Future<bool> showConfirm(BuildContext context, {required IconData icon, required String title, required String text, required String confirm, Color tone = AppColors.redFg, Color toneBg = AppColors.redBg, String cancel = 'Retour'}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 28),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 24, 22, 20),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(width: 56, height: 56, decoration: BoxDecoration(color: toneBg, shape: BoxShape.circle), child: Icon(icon, color: tone)),
            const SizedBox(height: 12),
            Text(title, textAlign: TextAlign.center, style: AppText.title(21)),
            const SizedBox(height: 8),
            Text(text, textAlign: TextAlign.center, style: AppText.body(14, c: const Color(0xFF5E6B57), h: 1.5)),
            const SizedBox(height: 18),
            PrimaryButton(confirm, color: tone, height: 50, onTap: () => Navigator.pop(ctx, true)),
            const SizedBox(height: 8),
            SoftButton(cancel, onTap: () => Navigator.pop(ctx, false)),
          ]),
        ),
      ),
    ),
  );
  return r ?? false;
}

void showToast(BuildContext context, String text) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Row(children: [const Icon(Icons.check_rounded, color: AppColors.greenBar, size: 18), const SizedBox(width: 8), Text(text, style: AppText.body(14, w: FontWeight.w700, c: AppColors.cream))]),
    backgroundColor: AppColors.greenDark,
    behavior: SnackBarBehavior.floating,
    shape: const StadiumBorder(),
    duration: const Duration(milliseconds: 1600),
  ));
}
