import 'package:flutter/material.dart';

import '../services/app_localizations.dart';

class AppConstants {
  static const List<Map<String, dynamic>> femmeCategories = [
    {'name': 'Coupe', 'icon': Icons.content_cut},
    {'name': 'Coiffure', 'icon': Icons.cut},
    {'name': 'Cils & Sourcils', 'icon': Icons.visibility},
    {'name': 'Ongles', 'icon': Icons.back_hand},
    {'name': 'Épilation', 'icon': Icons.auto_fix_high},
    {'name': 'Visage', 'icon': Icons.face},
    {'name': 'Massage', 'icon': Icons.spa},
    {'name': 'Maquillage', 'icon': Icons.brush},
    {'name': 'Coloration', 'icon': Icons.palette},
    {'name': 'Soin capillaire', 'icon': Icons.water_drop},
    {'name': 'Autre', 'icon': Icons.more_horiz},
  ];

  static const List<Map<String, dynamic>> hommeCategories = [
    {'name': 'Coupe', 'icon': Icons.content_cut},
    {'name': 'Coiffure', 'icon': Icons.cut},
    {'name': 'Barbe', 'icon': Icons.face_retouching_natural},
    {'name': 'Hammam & Spa', 'icon': Icons.hot_tub},
    {'name': 'Soin visage', 'icon': Icons.face},
    {'name': 'Manucure', 'icon': Icons.back_hand},
    {'name': 'Épilation', 'icon': Icons.auto_fix_high},
    {'name': 'Massage', 'icon': Icons.spa},
    {'name': 'Soin corps', 'icon': Icons.self_improvement},
    {'name': 'Tatouage', 'icon': Icons.draw},
    {'name': 'Autre', 'icon': Icons.more_horiz},
  ];

  /// Returns categories based on salon type.
  static List<Map<String, dynamic>> categoriesFor(String salonType) {
    switch (salonType) {
      case 'homme':
        return hommeCategories;
      case 'mixte':
        return [...femmeCategories, ...hommeCategories.where(
          (h) => !femmeCategories.any((f) => f['name'] == h['name']),
        )];
      default:
        return femmeCategories;
    }
  }

  /// Legacy accessor — defaults to femme categories.
  static List<Map<String, dynamic>> get categories => femmeCategories;

  static List<String> categoryNamesFor(String salonType) =>
      categoriesFor(salonType).map((c) => c['name'] as String).toList();

  // Les catégories sont enregistrées en français (donnée partagée avec le
  // site et l'app cliente) : on ne traduit qu'à l'affichage.
  static const Map<String, String> _categoryKeys = {
    'Coupe': 'svc_category_cut',
    'Coiffure': 'svc_category_styling',
    'Cils & Sourcils': 'svc_category_lashes_brows',
    'Ongles': 'svc_category_nails',
    'Épilation': 'svc_category_waxing',
    'Visage': 'svc_category_face',
    'Massage': 'svc_category_massage',
    'Maquillage': 'svc_category_makeup',
    'Coloration': 'svc_category_color',
    'Soin capillaire': 'svc_category_hair_care',
    'Autre': 'svc_category_other',
    'Barbe': 'svc_category_beard',
    'Hammam & Spa': 'svc_category_hammam_spa',
    'Soin visage': 'svc_category_facial',
    'Manucure': 'svc_category_manicure',
    'Soin corps': 'svc_category_body_care',
    'Tatouage': 'svc_category_tattoo',
  };

  /// Nom affiché d'une catégorie ; une catégorie hors liste reste telle quelle.
  static String categoryLabel(AppLocalizations? l, String name) {
    final key = _categoryKeys[name];
    if (key == null || l == null) return name;
    final t = l.tr(key);
    return t == key ? name : t;
  }

  static List<String> get categoryNames =>
      femmeCategories.map((c) => c['name'] as String).toList();
}
