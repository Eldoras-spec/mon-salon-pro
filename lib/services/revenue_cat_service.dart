import 'dart:io' show Platform;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:purchases_flutter/purchases_flutter.dart';

/// Thin wrapper around RevenueCat's `Purchases` SDK.
///
/// - Configured once at app start via [initialize].
/// - Call [loginUser] after Firebase Auth sign-in so the RC subscriber ID
///   matches the Firebase UID (server webhooks use the same ID to update
///   the salon plan).
/// - Call [logoutUser] on sign-out.
///
/// Entitlement checks and purchase flows live in the UI (OwnerUpgradeScreen).
class RevenueCatService {
  // Public SDK keys — safe to ship in the app binary.
  static const String _iosApiKey = 'appl_fwZVnJtEfBKIBQADmepumjRAGkl';
  static const String _androidApiKey = 'goog_DKRzvSIIlnmXYGHJOAqlirAZwvz';
  // Web dashboard — RevenueCat Web Billing (Stripe). The sandbox key is
  // used on a local build (127.0.0.1 / localhost) so test cards never hit
  // the live account.
  static const String _webApiKey = 'rcb_FsdxxRiXamxZCjrFMupqNxaSsrBw';
  static const String _webSandboxApiKey = 'rcb_sb_vBceWYMNCDdIphUGBfGInChzz';

  static bool get _isLocalWeb {
    final host = Uri.base.host;
    return host == 'localhost' || host == '127.0.0.1';
  }

  /// RevenueCat entitlement identifiers — must match those defined in the
  /// RevenueCat dashboard (Product catalog → Entitlements).
  static const String entitlementEssentiel = 'essentiel';
  static const String entitlementBusiness = 'business';

  /// Offering identifier queried at runtime — matches the "default"
  /// offering defined in RevenueCat with 2 packages: essentiel_monthly,
  /// business_monthly.
  static const String defaultOfferingId = 'default';
  static const String packageEssentielMonthly = 'essentiel_monthly';
  static const String packageBusinessMonthly = 'business_monthly';

  static bool _initialized = false;

  /// True once the SDK is configured (web: after the owner signed in).
  static bool get isConfigured => _initialized;

  /// Configure the SDK with the platform-specific API key. Safe to call
  /// multiple times — subsequent calls are no-ops. On the web the SDK needs
  /// the app user id at configure time, so it's configured in [loginUser].
  static Future<void> initialize() async {
    if (_initialized || kIsWeb) return;

    String? apiKey;
    if (Platform.isIOS) {
      apiKey = _iosApiKey;
    } else if (Platform.isAndroid && _androidApiKey.isNotEmpty) {
      apiKey = _androidApiKey;
    }
    if (apiKey == null || apiKey.isEmpty) return;

    await Purchases.setLogLevel(
      kDebugMode ? LogLevel.debug : LogLevel.warn,
    );
    await Purchases.configure(PurchasesConfiguration(apiKey));
    _initialized = true;
  }

  /// Identify the current Firebase user to RevenueCat. After login the
  /// webhook events sent to the Cloud Function will carry this UID as
  /// `app_user_id`, letting the CF look up `salons/{uid}` directly.
  static Future<void> loginUser(String firebaseUid) async {
    if (kIsWeb && !_initialized) {
      try {
        await Purchases.configure(
          PurchasesConfiguration(_isLocalWeb ? _webSandboxApiKey : _webApiKey)
            ..appUserID = firebaseUid,
        );
        _initialized = true;
      } catch (e) {
        debugPrint('RevenueCatService web configure failed: $e');
      }
      return;
    }
    if (!_initialized) return;
    try {
      await Purchases.logIn(firebaseUid);
    } catch (e) {
      debugPrint('RevenueCatService.loginUser failed: $e');
    }
  }

  /// Clear the RC identity on sign-out — future purchases are attributed
  /// to a new anonymous ID until the next login.
  static Future<void> logoutUser() async {
    if (!_initialized) return;
    try {
      await Purchases.logOut();
    } catch (e) {
      // Happens if the user was already anonymous — safe to ignore.
      debugPrint('RevenueCatService.logoutUser: $e');
    }
  }

  /// Sync the current Firebase Auth user to RC at app start (handles
  /// the case where the user is already signed in when main() runs).
  static Future<void> syncCurrentUser() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid != null) await loginUser(uid);
  }
}
