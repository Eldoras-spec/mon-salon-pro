import 'package:flutter/material.dart';

/// Palette Mon Salon Pro (redesign 2026-10, maquettes Claude Design).
///
/// The legacy `brand*` / `secondary*` scales are kept (used ~2500 times)
/// but remapped onto the warm palette of the mockups: slates → cream /
/// beige / olive greys, darkest brand → deep green text. New code should
/// prefer the semantic names below (`green`, `cream`, `textMuted`...).
class AppColors {
  AppColors._();

  // ── Marque (maquettes) ──
  static const Color green = Color(0xFF558148); // CTA
  static const Color greenDeep = Color(0xFF3A4A33); // titres / texte principal
  static const Color greenDark = Color(0xFF2E3A28); // hero, puces actives
  static const Color greenLight = Color(0xFFE6EEDF); // fond actif clair
  static const Color greenSoft = Color(0xFFEEF3EA);
  static const Color greenOk = Color(0xFF3F6B35);
  static const Color greenMint = Color(0xFFBFE0AE);
  static const Color greenBar = Color(0xFF9CC98A);

  // ── Neutres ──
  static const Color cream = Color(0xFFF5F1EA); // fond écran
  static const Color beige = Color(0xFFF2EFE9); // cartes secondaires
  static const Color beigeDark = Color(0xFFEAE5DC); // fond segmenté
  static const Color white = Color(0xFFFFFFFF);
  static const Color border = Color(0xFFE4DED3);
  static const Color divider = Color(0xFFF0EBE2);
  static const Color textMuted = Color(0xFF6A7A62);
  static const Color textDisabled = Color(0xFF9AA593);

  // ── Statuts ──
  static const Color blueBg = Color(0xFFE1E8EF);
  static const Color blueFg = Color(0xFF3E5872);
  static const Color orangeBg = Color(0xFFF8E5D3);
  static const Color orangeFg = Color(0xFF9A4F14);
  static const Color amberBg = Color(0xFFFBEFD9);
  static const Color amberFg = Color(0xFF8A5D0E);
  static const Color redBg = Color(0xFFF7E3DF);
  static const Color redFg = Color(0xFFA6402F);
  static const Color redDot = Color(0xFFD2553F);
  static const Color goldBg = Color(0xFFF3EAD3);
  static const Color goldFg = Color(0xFF7A5C1A);
  static const Color gold = Color(0xFFE8C77A);
  static const Color terraBg = Color(0xFFF4E4D8);
  static const Color terraFg = Color(0xFF8A4B26);
  static const Color plumBg = Color(0xFFECE2EA);
  static const Color plumFg = Color(0xFF6E3F65);
  static const Color whatsapp = Color(0xFF25D366);

  /// Tons d'avatar (fond, texte).
  static const avatarTones = <(Color, Color)>[
    (Color(0xFFE3ECDD), Color(0xFF2F4A27)),
    (Color(0xFFF4E4D8), Color(0xFF6B3E20)),
    (Color(0xFFE1E8EF), Color(0xFF2F445A)),
    (Color(0xFFF3EAD3), Color(0xFF5E4714)),
    (Color(0xFFECE2EA), Color(0xFF5A3352)),
  ];

  static (Color, Color) toneFor(String name) {
    final sum = name.codeUnits.fold<int>(0, (a, c) => a + c);
    return avatarTones[sum % avatarTones.length];
  }

  // ── Échelle verte historique (remappée) ──
  static const Color brand50 = greenSoft;
  static const Color brand100 = greenLight;
  static const Color brand200 = Color(0xFFCFE2C5);
  static const Color brand300 = greenBar;
  static const Color brand400 = Color(0xFF7BAF6D);
  static const Color brand500 = Color(0xFF6A9B5C);
  static const Color brand600 = green;
  static const Color brand700 = greenOk;
  static const Color brand800 = Color(0xFF38542E);
  static const Color brand900 = greenDark;
  static const Color brand950 = greenDeep;

  // ── Échelle neutre historique (ardoises → crème / olive) ──
  static const Color secondary50 = cream;
  static const Color secondary100 = beige;
  static const Color secondary200 = border;
  static const Color secondary300 = Color(0xFFD6CFC2);
  static const Color secondary400 = textDisabled;
  static const Color secondary500 = textMuted;
  static const Color secondary600 = Color(0xFF55644E);
  static const Color secondary700 = Color(0xFF46553F);
  static const Color secondary800 = greenDeep;
  static const Color secondary900 = greenDark;

  // Gold Extension
  static const Color gold400 = Color(0xFFFBBF24);
  static const Color gold500 = Color(0xFFF59E0B);
  static const Color gold600 = Color(0xFFD97706);

  // General Accessors
  static const Color background = cream;
  static const Color textPrimary = greenDeep;
  static const Color textSecondary = textMuted;
  static const Color primary = green;
}
