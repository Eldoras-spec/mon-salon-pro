import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';

import '../models/conversation_model.dart';
import '../models/message_model.dart';
import 'app_localizations.dart';

/// URL de la base Realtime Database (Belgique, europe-west1). En constante,
/// comme Varicoach, pour ne pas dépendre de `flutterfire configure`.
const String kRtdbUrl =
    'https://monsalon-default-rtdb.europe-west1.firebasedatabase.app';

/// Messagerie salon ↔ cliente sur Realtime Database (depuis le 29/11/2026).
///
/// - `chats/{clientUid}~{salonId}/messages/{pushId}` : messages (création
///   seule ; le salon peut seulement répondre à une demande personnalisée).
/// - `salonChats/{salonId}/{convId}` : index tenu par le serveur
///   (`onChatMessage`), avec le nombre de non-lus du salon.
/// - `presence/{uid}` : fil ouvert à l'écran (pas de bannière push sur ce fil).
/// Les réponses automatiques (bienvenue, hors horaires) sont écrites par le
/// serveur.
class MessageService {
  static FirebaseDatabase get _db =>
      FirebaseDatabase.instanceFor(app: Firebase.app(), databaseURL: kRtdbUrl);

  /// Id déterministe du fil : `{clientUid}~{salonId}`.
  static String conversationId(String clientId, String salonId) =>
      '$clientId~$salonId';

  /// Neutral previews written by the server for non-text messages.
  static const String previewPhoto = '📷';
  static const String previewCustomRequest = '✂️';

  /// Localizes a stored `lastMessage` preview for display.
  static String displayPreview(String raw, AppLocalizations? l) {
    final photo = l?.tr('chat_preview_photo') ?? 'Photo';
    final custom = l?.tr('chat_custom_request') ?? 'Demande personnalisée';
    final v = raw.trim();
    if (v == previewPhoto || v == '📷 Photo') return '$previewPhoto $photo';
    if (v == '📷 Demande personnalisée') return '$previewCustomRequest $custom';
    if (v.startsWith(previewCustomRequest)) {
      final rest = v.substring(previewCustomRequest.length).trim();
      return rest.isEmpty
          ? '$previewCustomRequest $custom'
          : '$previewCustomRequest $custom · $rest';
    }
    return v;
  }

  // ── Send a message ────────────────────────────────────────────────────────

  /// Sends a text message from the salon side (owner or manager). The
  /// conversation must already exist (created by the client).
  Future<void> sendMessage({
    required String convId,
    required String senderId,
    required String text,
    required bool senderIsClient,
    String langCode = 'fr',
    String? imageUrl,
    String type = 'text',
    Map<String, dynamic>? extraData,
  }) async {
    final msg = <String, dynamic>{
      'senderId': senderId,
      'text': text.trim(),
      'sentAt': ServerValue.timestamp,
      'type': type == 'image' ? 'image' : 'text',
    };
    if (imageUrl != null && imageUrl.isNotEmpty) msg['imageUrl'] = imageUrl;
    await _db.ref('chats/$convId/messages').push().set(msg);
  }

  // ── Streams ───────────────────────────────────────────────────────────────

  /// Max conversations / messages fetched per stream. UI shows "Load older"
  /// to paginate beyond this window.
  static const int _conversationsLimit = 50;
  static const int _messagesLimit = 50;

  static List<ConversationModel> _indexToList(
    DataSnapshot snap, {
    required bool clientSide,
  }) {
    final out = <ConversationModel>[];
    for (final c in snap.children) {
      final v = c.value;
      if (c.key == null || v is! Map) continue;
      out.add(ConversationModel.fromIndex(c.key!, v, clientSide: clientSide));
    }
    out.sort((a, b) => b.lastMessageAt.compareTo(a.lastMessageAt));
    return out;
  }

  static List<MessageModel> _messagesToList(DataSnapshot snap) {
    final out = <MessageModel>[];
    for (final c in snap.children) {
      final v = c.value;
      if (c.key == null || v is! Map) continue;
      out.add(MessageModel.fromRtdb(c.key!, v));
    }
    out.sort((a, b) => a.sentAt.compareTo(b.sentAt));
    return out;
  }

  Query _index(String root, String id) => _db
      .ref('$root/$id')
      .orderByChild('lastMessageAt')
      .limitToLast(_conversationsLimit);

  /// 50 most recent conversations for a client (newest first).
  Stream<List<ConversationModel>> getClientConversations(String clientId) {
    return _index('clientChats', clientId)
        .onValue
        .map((e) => _indexToList(e.snapshot, clientSide: true));
  }

  /// 50 most recent conversations for a salon (owner view, newest first).
  /// [ownerId] = salon id (the salon doc id is the owner uid).
  Stream<List<ConversationModel>> getOwnerConversations(String ownerId) {
    return _index('salonChats', ownerId)
        .onValue
        .map((e) => _indexToList(e.snapshot, clientSide: false));
  }

  /// 50 most recent messages for a conversation, returned oldest → newest.
  Stream<List<MessageModel>> getMessages(String convId) {
    return _db
        .ref('chats/$convId/messages')
        .orderByChild('sentAt')
        .limitToLast(_messagesLimit)
        .onValue
        .map((e) => _messagesToList(e.snapshot));
  }

  /// Fetch [_messagesLimit] older messages BEFORE [olderThan] (sentAt cursor).
  /// One-shot (no stream). Returns messages oldest → newest. Empty = no more.
  Future<List<MessageModel>> getOlderMessages(
    String convId,
    DateTime olderThan,
  ) async {
    final snap = await _db
        .ref('chats/$convId/messages')
        .orderByChild('sentAt')
        .endBefore(olderThan.millisecondsSinceEpoch)
        .limitToLast(_messagesLimit)
        .get();
    return _messagesToList(snap);
  }

  /// Total unread messages for the salon (same query as the list, so the
  /// SDK shares one listener).
  Stream<int> getOwnerUnreadCount(String ownerId) {
    return _index('salonChats', ownerId).onValue.map((e) {
      var n = 0;
      for (final c in e.snapshot.children) {
        final v = c.value;
        if (v is Map) n += (v['unread'] as num?)?.toInt() ?? 0;
      }
      return n;
    });
  }

  // ── Mark as read ──────────────────────────────────────────────────────────

  Future<void> _resetUnread(String path) async {
    try {
      final ref = _db.ref(path);
      final v = (await ref.get()).value;
      if (v is num && v > 0) await ref.set(0);
    } catch (e) {
      debugPrint('MessageService.markRead $path: $e');
    }
  }

  Future<void> markReadByOwner(String convId) async {
    final ids = ConversationModel.splitId(convId);
    if (ids == null) return;
    await _resetUnread('salonChats/${ids.$2}/$convId/unread');
  }

  Future<void> markReadByClient(String convId) async {
    final ids = ConversationModel.splitId(convId);
    if (ids == null) return;
    await _resetUnread('clientChats/${ids.$1}/$convId/unread');
  }

  // ── Update custom request status ──────────────────────────────────────────

  Future<void> updateCustomRequest({
    required String convId,
    required String messageId,
    required String status, // 'approved' or 'rejected'
    double? proposedPrice,
    int? proposedDuration,
    String? ownerResponse,
    String? proposedServiceName,
  }) async {
    final data = <String, dynamic>{
      'customRequestStatus': status,
    };
    if (proposedPrice != null) data['proposedPrice'] = proposedPrice;
    if (proposedDuration != null) data['proposedDuration'] = proposedDuration;
    if (ownerResponse != null) data['ownerResponse'] = ownerResponse;
    if (proposedServiceName != null) {
      data['proposedServiceName'] = proposedServiceName;
    }
    await _db.ref('chats/$convId/messages/$messageId').update(data);
  }

  // ── Presence ──────────────────────────────────────────────────────────────

  /// Marque le fil [convId] comme ouvert à l'écran : la fonction serveur
  /// envoie alors le push sans bannière. Retiré à la fermeture de l'écran,
  /// en arrière-plan, et automatiquement si la connexion est coupée.
  static Future<void> enterChat(String uid, String convId) async {
    try {
      final ref = _db.ref('presence/$uid');
      await ref.onDisconnect().remove();
      await ref.set({'convId': convId, 'at': ServerValue.timestamp});
    } catch (e) {
      debugPrint('MessageService.enterChat: $e');
    }
  }

  static Future<void> leaveChat(String uid) async {
    try {
      final ref = _db.ref('presence/$uid');
      await ref.remove();
      await ref.onDisconnect().cancel();
    } catch (e) {
      debugPrint('MessageService.leaveChat: $e');
    }
  }
}
