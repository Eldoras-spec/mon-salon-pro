// Coque de page des écrans Abonnements. Remplace `AppPage` de l'export
// Claude Design (qui portait la barre du bas / la barre latérale de la
// maquette) : dans l'app, ces écrans sont poussés par-dessus le shell, donc
// pas de navigation ici, seulement le fond crème et les marges du design.
import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import '../../utils/tablet_helper.dart';

class SubPage extends StatelessWidget {
  const SubPage({
    super.key,
    this.navKey = '',
    required this.child,
    this.scroll = true,
    this.padding,
    this.showNav = true,
    this.background = AppColors.cream,
  });
  final String navKey;
  final Widget child;
  final bool scroll, showNav;
  final EdgeInsets? padding;
  final Color background;

  @override
  Widget build(BuildContext context) {
    final tablet = isTablet(context);
    final pad = padding ?? (tablet ? const EdgeInsets.fromLTRB(28, 24, 28, 28) : const EdgeInsets.fromLTRB(20, 10, 20, 40));
    final body = scroll ? SingleChildScrollView(padding: pad, child: child) : Padding(padding: pad, child: child);
    return Scaffold(backgroundColor: background, body: SafeArea(child: body));
  }
}
