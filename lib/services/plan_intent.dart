// Lien du site vers une formule : `/dashboard/?plan=essentiel|business`
// (page Tarifs, propriétaire déjà connecté). La formule est gardée en
// mémoire locale (elle survit à une connexion), puis MainAppScaffold ouvre
// directement le paiement web de cette formule.
//
// Marqueur de session « propriétaire connecté au tableau de bord » : le site
// (assets/site/ms.js) lit `localStorage['flutter.msProSession']` pour
// remplacer « Créer mon salon gratuitement » par « Mon tableau de bord » et
// envoyer les boutons des formules vers le paiement.
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:shared_preferences/shared_preferences.dart';

import 'plan_config.dart';

class PlanIntent {
  static const _key = 'pendingWebPlan';
  static const _sessionKey = 'msProSession';

  /// Au démarrage (web) : lit `?plan=` dans l'URL.
  static Future<void> captureFromUrl() async {
    if (!kIsWeb) return;
    final p = Uri.base.queryParameters['plan'];
    if (p != PlanConfig.planEssentiel && p != PlanConfig.planBusiness) return;
    try {
      (await SharedPreferences.getInstance()).setString(_key, p!);
    } catch (_) {}
  }

  /// Rend la formule demandée (une seule fois) et l'efface.
  static Future<String?> consume() async {
    if (!kIsWeb) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      final p = prefs.getString(_key);
      if (p != null) await prefs.remove(_key);
      return p;
    } catch (_) {
      return null;
    }
  }

  /// Propriétaire connecté au tableau de bord web (true) ou déconnecté.
  static Future<void> setOwnerSession(bool on) async {
    if (!kIsWeb) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      on ? await prefs.setBool(_sessionKey, true) : await prefs.remove(_sessionKey);
    } catch (_) {}
  }
}
