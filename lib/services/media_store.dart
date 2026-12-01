import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart' show XFile;

/// Médias (photos + vidéos) sur Cloudflare R2, servis par media.appmonsalon.com.
///
/// Envoi : la Cloud Function `getMediaUploadUrl` choisit le chemin et renvoie
/// une URL PUT pré-signée (type et taille signés) ; l'app envoie le fichier
/// directement à R2, sans jamais voir les clés.
///
/// Suppression : `deleteMedia`, qui accepte les URL R2 et les anciennes URL
/// Firebase Storage (photos pas encore transférées).
class MediaStore {
  MediaStore._();

  static const _types = <String, String>{
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'png': 'image/png',
    'webp': 'image/webp',
    'heic': 'image/heic',
    'gif': 'image/gif',
    'mp4': 'video/mp4',
    'm4v': 'video/mp4',
    'mov': 'video/quicktime',
    'webm': 'video/webm',
  };

  static String? _typeOf(XFile f) {
    final mime = f.mimeType?.toLowerCase();
    if (mime != null && _types.containsValue(mime)) return mime;
    for (final s in [f.name, f.path]) {
      final dot = s.lastIndexOf('.');
      if (dot > 0 && dot < s.length - 1) {
        final t = _types[s.substring(dot + 1).toLowerCase()];
        if (t != null) return t;
      }
    }
    return null;
  }

  static Future<Map<String, dynamic>> _ticket({
    required String kind,
    required String contentType,
    required int size,
    String? salonId,
    String? folder,
  }) async {
    final res = await FirebaseFunctions.instance.httpsCallable('getMediaUploadUrl').call({
      'kind': kind,
      'contentType': contentType,
      'size': size,
      if (salonId != null) 'salonId': salonId,
      if (folder != null) 'folder': folder,
    });
    return Map<String, dynamic>.from(res.data as Map);
  }

  // Content-Length (signé lui aussi) est posé par le client http à partir du
  // corps ou de `contentLength` ; un navigateur refuse qu'on le fixe à la main.
  static Map<String, String> _headers(Map<String, dynamic> t) => {
        'Content-Type': t['contentType'] as String,
        'Cache-Control': t['cacheControl'] as String,
      };

  static void _check(int status) {
    if (status < 200 || status >= 300) {
      throw HttpException('R2 upload failed ($status)');
    }
  }

  /// Envoie [file] et renvoie son URL publique.
  ///
  /// [kind] : `salon` (avec [salonId] + [folder] : gallery, logo, cover, team,
  /// designs, before_after, onboarding, plans), `product` (avec [salonId]) ou
  /// `avatar`. [onProgress] reçoit une valeur entre 0 et 1.
  static Future<String> uploadFile(
    XFile file, {
    required String kind,
    String? salonId,
    String? folder,
    void Function(double progress)? onProgress,
  }) async {
    final contentType = _typeOf(file);
    if (contentType == null) throw const FormatException('Unsupported file type');
    final size = await file.length();
    final t = await _ticket(kind: kind, contentType: contentType, size: size, salonId: salonId, folder: folder);
    final uri = Uri.parse(t['uploadUrl'] as String);

    if (kIsWeb) {
      final res = await http.put(uri, headers: _headers(t), body: await file.readAsBytes());
      _check(res.statusCode);
      onProgress?.call(1);
      return t['publicUrl'] as String;
    }

    // dart:io directement : `flush()` après chaque morceau attend qu'il soit
    // parti sur le réseau, donc la progression suit l'envoi réel (avec
    // http.StreamedRequest elle atteignait 100 % dès la lecture du fichier,
    // puis restait figée pendant tout l'envoi).
    final client = HttpClient();
    try {
      final req = await client.putUrl(uri);
      req.contentLength = size;
      _headers(t).forEach(req.headers.set);
      var sent = 0;
      await for (final chunk in File(file.path).openRead()) {
        req.add(chunk);
        await req.flush();
        sent += chunk.length;
        onProgress?.call(size > 0 ? sent / size : 1);
      }
      final res = await req.close();
      await res.drain<void>();
      _check(res.statusCode);
    } finally {
      client.close();
    }
    return t['publicUrl'] as String;
  }

  /// Envoie des octets déjà en mémoire (ex. miniature de vidéo).
  static Future<String> uploadBytes(
    Uint8List bytes, {
    required String contentType,
    required String kind,
    String? salonId,
    String? folder,
  }) async {
    final t = await _ticket(kind: kind, contentType: contentType, size: bytes.length, salonId: salonId, folder: folder);
    final res = await http.put(Uri.parse(t['uploadUrl'] as String), headers: _headers(t), body: bytes);
    _check(res.statusCode);
    return t['publicUrl'] as String;
  }

  /// Supprime des médias (R2 ou Firebase). Sans effet sur une URL vide ou
  /// étrangère. Renvoie les octets libérés (0 si inconnu). Ne lève jamais.
  static Future<int> delete(Iterable<String?> urls) async {
    final list = urls.whereType<String>().where((u) => u.startsWith('http')).toList();
    if (list.isEmpty) return 0;
    var freed = 0;
    try {
      for (var i = 0; i < list.length; i += 50) {
        final res = await FirebaseFunctions.instance.httpsCallable('deleteMedia').call({
          'urls': list.sublist(i, i + 50 > list.length ? list.length : i + 50),
        });
        freed += ((res.data as Map?)?['freedBytes'] as num?)?.toInt() ?? 0;
      }
    } catch (e) {
      debugPrint('MediaStore.delete: $e');
    }
    return freed;
  }

  /// Supprime des designs de prestation (fichier + miniature) et rend la
  /// taille des fichiers principaux au compteur `galleryStorageUsed` du salon
  /// (seul le fichier principal est compté à l'envoi, jamais la miniature).
  /// Ne lève jamais.
  static Future<void> deleteDesigns(String salonId, Iterable<Map> items) async {
    final list = items.toList();
    if (list.isEmpty) return;
    unawaited(delete(list.map((i) => i['thumbnailUrl'] as String?)));
    final freed = await delete(list.map((i) => i['url'] as String?));
    if (freed <= 0 || salonId.isEmpty) return;
    try {
      await FirebaseFirestore.instance
          .collection('salons')
          .doc(salonId)
          .update({'galleryStorageUsed': FieldValue.increment(-freed)});
    } catch (e) {
      debugPrint('MediaStore.deleteDesigns: $e');
    }
  }

  /// Supprime toutes les anciennes photos de profil de l'utilisateur
  /// connecté, sauf [keepUrl]. Ne lève jamais.
  static Future<void> cleanupAvatars(String keepUrl) async {
    try {
      await FirebaseFunctions.instance.httpsCallable('deleteMedia').call({'avatarKeep': keepUrl});
    } catch (e) {
      debugPrint('MediaStore.cleanupAvatars: $e');
    }
  }
}
