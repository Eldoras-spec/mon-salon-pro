import 'package:flutter/material.dart';

import '../../utils/tablet_helper.dart';

export '../../utils/tablet_helper.dart' show isTablet;
/// Largeur max de lecture (formulaires, textes).
class MaxWidth extends StatelessWidget {
  const MaxWidth({super.key, required this.child, this.width = 720});
  final Widget child;
  final double width;
  @override
  Widget build(BuildContext context) => Align(alignment: Alignment.topCenter, child: ConstrainedBox(constraints: BoxConstraints(maxWidth: width), child: child));
}

/// Carte centrée sur fond uni (connexion, profils, mot de passe oublié).
class CenteredPanel extends StatelessWidget {
  const CenteredPanel({super.key, required this.child, this.width = 500});
  final Widget child;
  final double width;
  @override
  Widget build(BuildContext context) => Center(child: SingleChildScrollView(padding: const EdgeInsets.all(24), child: ConstrainedBox(constraints: BoxConstraints(maxWidth: width), child: child)));
}

/// Maître-détail : liste à gauche, panneau à droite (tablette). Sur téléphone : liste seule.
class MasterDetail extends StatelessWidget {
  const MasterDetail({super.key, required this.master, required this.detail, this.masterWidth = 380});
  final Widget master;
  final Widget? detail;
  final double masterWidth;
  @override
  Widget build(BuildContext context) {
    if (!isTablet(context) || detail == null) return master;
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(width: masterWidth, child: master),
      const SizedBox(width: 20),
      Expanded(child: detail!),
    ]);
  }
}

/// Grille de cartes : 1 colonne téléphone, 2–3 colonnes tablette.
class ResponsiveGrid extends StatelessWidget {
  const ResponsiveGrid({super.key, required this.children, this.tabletColumns = 2, this.gap = 16});
  final List<Widget> children;
  final int tabletColumns;
  final double gap;
  @override
  Widget build(BuildContext context) {
    final cols = isTablet(context) ? tabletColumns : 1;
    if (cols == 1) return Column(children: [for (final c in children) Padding(padding: EdgeInsets.only(bottom: gap), child: c)]);
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i += cols) {
      rows.add(Padding(
        padding: EdgeInsets.only(bottom: gap),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (var j = 0; j < cols; j++) ...[
              if (j > 0) SizedBox(width: gap),
              Expanded(child: i + j < children.length ? children[i + j] : const SizedBox()),
            ]
          ]),
      ));
    }
    return Column(children: rows);
  }
}
