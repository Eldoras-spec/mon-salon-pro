import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'media_store.dart';
import 'package:cloud_functions/cloud_functions.dart';
import '../models/user_model.dart';
import 'database_service.dart';
import 'locale_service.dart';
import 'plan_intent.dart';

/// « Mot de passe oublié » avec NOTRE e-mail : la Cloud Function
/// `monsalonPasswordReset` (functions/src/monsalonMail.ts) l'envoie depuis
/// noreply@appmonsalon.com, dans la langue de l'app, avec un lien vers
/// monsalon.web.app/auth/action. Si la fonction est injoignable, repli sur
/// l'e-mail Firebase standard pour ne laisser personne bloqué. Les erreurs
/// utiles gardent les codes Firebase Auth que les écrans savent afficher.
Future<void> sendMonSalonPasswordReset(String email) async {
  final lang = (await LocaleService.getSavedLocale()).languageCode;
  try {
    await FirebaseFunctions.instance
        .httpsCallable('monsalonPasswordReset')
        .call({'email': email.trim(), 'lang': lang, 'app': 'pro'});
  } on FirebaseFunctionsException catch (e) {
    if (e.code == 'resource-exhausted') {
      throw FirebaseAuthException(code: 'too-many-requests');
    }
    if (e.code == 'invalid-argument') {
      throw FirebaseAuthException(code: 'invalid-email');
    }
    await FirebaseAuth.instance.sendPasswordResetEmail(email: email.trim());
  }
}

/// Issue d'une connexion Apple / Google (écran de connexion Pro).
enum SocialSignInOutcome { canceled, existing, created, clientAccount }

class AuthService {
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseFunctions _functions = FirebaseFunctions.instance;

  // Stream of auth state changes
  Stream<User?> get user => _auth.authStateChanges();

  // Get current user ID
  String? get currentUserId => _auth.currentUser?.uid;

  // Sign in with email and password
  Future<UserCredential?> signInWithEmail(String email, String password) async {
    try {
      return await _auth.signInWithEmailAndPassword(
        email: email,
        password: password,
      );
    } catch (e) {
      rethrow;
    }
  }

  // Register with email and details
  Future<UserCredential?> registerWithEmail({
    required String email,
    required String password,
    required String fullName,
    required String phone,
    required String city,
    required bool isClient,
  }) async {
    // Server-side rate limit check before creating the account
    await _functions.httpsCallable('checkSignupLimit').call({'email': email});

    try {
      UserCredential result = await _auth.createUserWithEmailAndPassword(
        email: email,
        password: password,
      );

      // Capture the app language (manual choice or device locale) at signup so
      // server-side messages localize from the very first session — the
      // locale_provider → users/{uid}.lang sync only runs once authenticated,
      // which can miss a brand-new owner's first session (e.g. the employee
      // login-code WhatsApp would otherwise fall back to English).
      final lang = (await LocaleService.getSavedLocale()).languageCode;

      // Create a user document in Firestore. If this write fails, delete
      // the just-created Auth user: an Auth account without its users doc
      // is signed out by the router and the email stays "already in use".
      try {
      await _firestore.collection('users').doc(result.user!.uid).set({
        'email': email,
        'fullName': fullName,
        'whatsapp': phone,
        'city': city,
        'userType': isClient ? 'client' : 'owner',
        'whatsappVerified': false,
        'lang': lang,
        'createdAt': FieldValue.serverTimestamp(),
      });
      } catch (e) {
        try {
          await result.user?.delete();
        } catch (_) {}
        rethrow;
      }

      // Record successful signup for server-side rate tracking
      try {
        await _functions.httpsCallable('recordSignup').call({});
      } catch (_) {}

      return result;
    } catch (e) {
      rethrow;
    }
  }

  /// Connexion Apple ou Google. Un compte qui n'existe pas encore devient un
  /// compte propriétaire (même document que l'inscription par e-mail) : le
  /// routeur enchaîne ensuite sur l'onboarding du salon. Un compte client est
  /// signalé à l'appelant, qui le déconnecte.
  Future<SocialSignInOutcome> signInWithSocial({required bool apple}) async {
    final UserCredential cred;
    String? providerName;
    try {
      if (kIsWeb) {
        cred = await _auth.signInWithPopup(apple
            ? (AppleAuthProvider()
              ..addScope('email')
              ..addScope('name'))
            : (GoogleAuthProvider()..setCustomParameters({'prompt': 'select_account'})));
      } else if (apple) {
        cred = await _auth.signInWithProvider(AppleAuthProvider()
          ..addScope('email')
          ..addScope('name'));
      } else {
        final g = await GoogleSignIn().signIn();
        if (g == null) return SocialSignInOutcome.canceled;
        final ga = await g.authentication;
        cred = await _auth.signInWithCredential(
          GoogleAuthProvider.credential(accessToken: ga.accessToken, idToken: ga.idToken),
        );
        providerName = g.displayName;
      }
    } on FirebaseAuthException catch (e) {
      final s = '${e.code} ${e.message}'.toLowerCase();
      if (s.contains('cancel') || s.contains('popup-closed') || s.contains('1001')) {
        return SocialSignInOutcome.canceled;
      }
      rethrow;
    }
    final user = cred.user;
    if (user == null) throw FirebaseAuthException(code: 'no-user');

    final ref = _firestore.collection('users').doc(user.uid);
    final doc = await ref.get().timeout(const Duration(seconds: 10));
    final type = doc.data()?['userType'];
    if (type == 'client') return SocialSignInOutcome.clientAccount;
    if (type != null) return SocialSignInOutcome.existing;

    final profile = cred.additionalUserInfo?.profile ?? const {};
    final email = user.email ?? (profile['email'] as String?) ?? '';
    var fullName = (providerName ?? user.displayName ?? '').trim();
    if (fullName.isEmpty) {
      fullName = [profile['firstName'], profile['lastName']].whereType<String>().join(' ').trim();
    }
    if (fullName.isEmpty) fullName = email.split('@').first;
    final lang = (await LocaleService.getSavedLocale()).languageCode;
    await ref.set({
      'email': email,
      'fullName': fullName,
      'whatsapp': '',
      'city': '',
      'userType': 'owner',
      'whatsappVerified': false,
      'lang': lang,
      'createdAt': FieldValue.serverTimestamp(),
    });
    try {
      await _functions.httpsCallable('recordSignup').call({});
    } catch (_) {}
    return SocialSignInOutcome.created;
  }

  // Fetch user model from Firestore
  /// Returns null ONLY when the document genuinely doesn't exist. Network /
  /// timeout / permission errors are rethrown: the router used to treat
  /// them as "orphan account" and sign the owner out on a bad connection.
  Future<UserModel?> getUserModel(String uid) async {
    final DocumentSnapshot doc = await _firestore
        .collection('users')
        .doc(uid)
        .get()
        .timeout(const Duration(seconds: 10));
    if (!doc.exists) return null;
    return UserModel.fromFirestore(doc);
  }

  // Send password reset email
  Future<void> sendPasswordResetEmail(String email) =>
      sendMonSalonPasswordReset(email);

  // Sign out
  Future<void> signOut() async {
    await PlanIntent.setOwnerSession(false); // le site ne propose plus « Mon tableau de bord »
    // Sans ça, Google ne redemande pas le compte à la connexion suivante.
    if (!kIsWeb) {
      try {
        await GoogleSignIn().signOut();
      } catch (_) {}
    }
    await _auth.signOut();
    DatabaseService.clearUserCache();
  }

  /// Delete account: removes all user data from Firestore + Storage, then
  /// deletes the Firebase Auth account. Requires recent authentication.
  Future<void> deleteAccount() async {
    final user = _auth.currentUser;
    if (user == null) throw Exception('Non connecté');
    final uid = user.uid;

    // ── Firestore cleanup (tolerant — errors don't block account deletion) ──

    Future<void> deleteQueryDocs(Query query) async {
      try {
        final snap = await query.get();
        if (snap.docs.isEmpty) return;
        final batch = _firestore.batch();
        for (final doc in snap.docs) {
          batch.delete(doc.reference);
        }
        await batch.commit();
      } catch (_) {}
    }

    Future<void> deleteSubcollection(DocumentReference parent, String name) async {
      try {
        final snap = await parent.collection(name).get();
        if (snap.docs.isEmpty) return;
        final b = _firestore.batch();
        for (final doc in snap.docs) b.delete(doc.reference);
        await b.commit();
      } catch (_) {}
    }

    // User document
    try { await _firestore.collection('users').doc(uid).delete(); } catch (_) {}

    // Appointments (as client)
    await deleteQueryDocs(
      _firestore.collection('appointments').where('clientId', isEqualTo: uid),
    );

    // Notifications
    await deleteQueryDocs(
      _firestore.collection('notifications').where('userId', isEqualTo: uid),
    );

    // Points
    await deleteQueryDocs(
      _firestore.collection('points').where('userId', isEqualTo: uid),
    );

    // If owner: delete salon + related data
    try {
      final salonSnap = await _firestore
          .collection('salons')
          .where('ownerId', isEqualTo: uid)
          .limit(1)
          .get();

      if (salonSnap.docs.isNotEmpty) {
        final salonRef = salonSnap.docs.first.reference;
        final salonId = salonSnap.docs.first.id;

        await deleteSubcollection(salonRef, 'teamMembers');
        await deleteSubcollection(salonRef, 'beforeAfter');

        await deleteQueryDocs(
          _firestore.collection('appointments').where('salonId', isEqualTo: salonId),
        );
        await deleteQueryDocs(
          _firestore.collection('promotions').where('salonId', isEqualTo: salonId),
        );
        await deleteQueryDocs(
          _firestore.collection('charges').where('salonId', isEqualTo: salonId),
        );
        await deleteQueryDocs(
          _firestore.collection('reviews').where('salonId', isEqualTo: salonId),
        );
        await deleteQueryDocs(
          _firestore.collection('waitlist').where('salonId', isEqualTo: salonId),
        );
        await deleteQueryDocs(
          _firestore.collection('inventory').where('salonId', isEqualTo: salonId),
        );
        await deleteQueryDocs(
          _firestore.collection('products').where('salonId', isEqualTo: salonId),
        );
        await deleteQueryDocs(
          _firestore.collection('orders').where('salonId', isEqualTo: salonId),
        );

        try { await salonRef.delete(); } catch (_) {}
      }
    } catch (_) {}

    // Conversations : sur Realtime Database depuis le 29/11/2026. Les fils
    // restent visibles côté cliente et sont supprimés au bout de 12 mois
    // sans message (CF cleanupOldChats).

    // ── Storage cleanup ──
    // Toutes les photos de profil (R2 + Firebase).
    await MediaStore.cleanupAvatars('');

    // ── Unlink phone provider to free the number immediately ──
    try {
      final hasPhone = user.providerData.any((p) => p.providerId == 'phone');
      if (hasPhone) {
        await user.unlink('phone');
      }
    } catch (_) { /* non-fatal */ }

    // ── Delete Firebase Auth account (must be last) ──
    try {
      await user.delete();
    } catch (_) {
      // Fallback: force-delete via Admin SDK (Cloud Function)
      try {
        await _functions.httpsCallable('forceDeleteSelf').call();
      } catch (_) { /* swallowed — caller will still be signed out */ }
    }
  }

  // Upload profile picture to Firebase Storage.
  // Versioned filename (timestamp) so the URL changes on each update —
  // otherwise the 7-day Cache-Control would serve stale avatars to
  // other clients who already fetched the previous version.
  Future<String> uploadProfilePicture(String uid, XFile imageFile) async {
    try {
      // R2 : user_profiles/{uid}_{ts}.jpg (chemin choisi par le serveur).
      final url = await MediaStore.uploadFile(imageFile, kind: 'avatar');
      // Best-effort cleanup of previous versions (R2 + Firebase), sans attendre.
      MediaStore.cleanupAvatars(url);
      return url;
    } catch (e) {
      rethrow;
    }
  }

  // Update profile image URL in Firestore
  Future<void> updateProfileImageUrl(String uid, String url) async {
    try {
      await _firestore.collection('users').doc(uid).update({
        'profileImageUrl': url,
      });
    } catch (e) {
      rethrow;
    }
  }
}
