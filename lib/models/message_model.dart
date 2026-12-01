/// Un message, lu depuis Realtime Database (`chats/{convId}/messages/{id}`,
/// `sentAt` en millisecondes, heure serveur). Modèle partagé : fichier
/// identique dans mon_salon et mon_salon_pro.
class MessageModel {
  final String id;
  final String senderId;
  final String text;
  final DateTime sentAt;
  final String? imageUrl;
  final String type; // 'text', 'image', 'custom_request', 'event_request'
  final bool isAutoReply;
  // Custom request fields
  final String? customRequestStatus; // 'pending', 'approved', 'rejected'
  final double? proposedPrice;
  final int? proposedDuration;
  final String? proposedServiceName;
  final String? ownerResponse;
  final String? clientPhone;

  MessageModel({
    required this.id,
    required this.senderId,
    required this.text,
    required this.sentAt,
    this.imageUrl,
    this.type = 'text',
    this.isAutoReply = false,
    this.customRequestStatus,
    this.proposedPrice,
    this.proposedDuration,
    this.proposedServiceName,
    this.ownerResponse,
    this.clientPhone,
  });

  /// Horodatage en ms (`sentAt`) : sert de curseur pour charger les plus anciens.
  int get sentAtMs => sentAt.millisecondsSinceEpoch;

  factory MessageModel.fromRtdb(String id, Map<dynamic, dynamic> d) {
    final at = (d['sentAt'] as num?)?.toInt();
    return MessageModel(
      id: id,
      senderId: (d['senderId'] as String?) ?? '',
      text: (d['text'] as String?) ?? '',
      sentAt: at != null
          ? DateTime.fromMillisecondsSinceEpoch(at)
          : DateTime.now(),
      imageUrl: d['imageUrl'] as String?,
      type: (d['type'] as String?) ?? 'text',
      isAutoReply: d['isAutoReply'] == true,
      customRequestStatus: d['customRequestStatus'] as String?,
      proposedPrice: (d['proposedPrice'] as num?)?.toDouble(),
      proposedDuration: (d['proposedDuration'] as num?)?.toInt(),
      proposedServiceName: d['proposedServiceName'] as String?,
      ownerResponse: d['ownerResponse'] as String?,
      clientPhone: d['clientPhone'] as String?,
    );
  }
}
