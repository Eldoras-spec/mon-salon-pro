// « C'est mon salon » : la fiche à revendiquer arrive par le lien du site
// (`/dashboard/?revendiquer=<placeId>`, tableau de bord web — voir
// functions/src/seo/render.ts urlRevendiquer). On la garde en mémoire
// locale pour qu'elle survive à la création du compte, puis le routeur
// (main.dart) ouvre ClaimOnboardingScreen au lieu de l'onboarding classique.
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ClaimIntent {
  static const _key = 'pendingClaimPlaceId';
  static final _valid = RegExp(r'^[A-Za-z0-9_-]{5,120}$');

  /// À appeler au démarrage (web) : lit `?revendiquer=` dans l'URL.
  static Future<void> captureFromUrl() async {
    if (!kIsWeb) return;
    final q = Uri.base.queryParameters;
    final id = q['revendiquer'] ?? q['claim'];
    if (id == null || !_valid.hasMatch(id)) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, id);
    } catch (_) {}
  }

  /// Inscription classique : le propriétaire a reconnu sa fiche dans la
  /// fenêtre « C'est votre salon ? » (téléphone comme web).
  static Future<void> set(String placeId) async {
    if (!_valid.hasMatch(placeId)) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, placeId);
    } catch (_) {}
  }

  static Future<String?> get() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final id = prefs.getString(_key);
      return (id != null && _valid.hasMatch(id)) ? id : null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> clear() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
    } catch (_) {}
  }
}

final claimIntentProvider = FutureProvider<String?>((ref) => ClaimIntent.get());

/// `users/{uid}.listingClaim` (écrit par les Cloud Functions claimListing /
/// resolveListingClaim) : {placeId, status, reason, listingPhone}.
final listingClaimStatusProvider =
    StreamProvider.autoDispose<Map<String, dynamic>?>((ref) {
  final uid = FirebaseAuth.instance.currentUser?.uid;
  if (uid == null) return Stream.value(null);
  return FirebaseFirestore.instance.doc('users/$uid').snapshots().map((s) {
    final v = s.data()?['listingClaim'];
    return v is Map ? Map<String, dynamic>.from(v) : null;
  });
});
