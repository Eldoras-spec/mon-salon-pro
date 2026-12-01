/// Une conversation salon ↔ cliente, lue depuis l'index Realtime Database
/// (`clientChats/{clientUid}/{convId}` ou `salonChats/{salonId}/{convId}`).
/// L'id du fil vaut `{clientUid}~{salonId}`. Modèle partagé : fichier
/// identique dans mon_salon et mon_salon_pro.
class ConversationModel {
  final String id;
  final String clientId;
  final String clientName;
  final String salonId;
  final String salonName;
  final String ownerId;
  final String lastMessage;
  final DateTime lastMessageAt;
  final int unreadByOwner;
  final int unreadByClient;
  final DateTime createdAt;

  ConversationModel({
    required this.id,
    required this.clientId,
    required this.clientName,
    required this.salonId,
    required this.salonName,
    required this.ownerId,
    required this.lastMessage,
    required this.lastMessageAt,
    required this.unreadByOwner,
    required this.unreadByClient,
    required this.createdAt,
  });

  /// `{clientUid}~{salonId}` → (clientId, salonId). Null si l'id est invalide.
  static (String, String)? splitId(String convId) {
    final p = convId.split('~');
    if (p.length != 2 || p[0].isEmpty || p[1].isEmpty) return null;
    return (p[0], p[1]);
  }

  /// Entrée d'index RTDB. [clientSide] = lue dans `clientChats` (le compteur
  /// `unread` est alors celui de la cliente), sinon dans `salonChats`.
  factory ConversationModel.fromIndex(
    String convId,
    Map<dynamic, dynamic> d, {
    required bool clientSide,
  }) {
    final ids = splitId(convId);
    final salonId = (d['salonId'] as String?) ?? ids?.$2 ?? '';
    final at = (d['lastMessageAt'] as num?)?.toInt();
    final when = at != null
        ? DateTime.fromMillisecondsSinceEpoch(at)
        : DateTime.now();
    final unread = (d['unread'] as num?)?.toInt() ?? 0;
    return ConversationModel(
      id: convId,
      clientId: (d['clientId'] as String?) ?? ids?.$1 ?? '',
      clientName: (d['clientName'] as String?) ?? '',
      salonId: salonId,
      salonName: (d['salonName'] as String?) ?? '',
      ownerId: salonId,
      lastMessage: (d['lastMessage'] as String?) ?? '',
      lastMessageAt: when,
      unreadByOwner: clientSide ? 0 : unread,
      unreadByClient: clientSide ? unread : 0,
      createdAt: when,
    );
  }
}
