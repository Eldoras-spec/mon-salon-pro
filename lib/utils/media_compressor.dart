import 'dart:io';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_compress/video_compress.dart';

/// Result of a compression operation. [file] is an XFile so the same flow
/// works on mobile (a path on disk) and on the web (an in-memory blob).
class CompressionResult {
  CompressionResult({required this.file, required this.originalSize, required this.compressedSize});
  final XFile file;
  final int originalSize;
  final int compressedSize;

  double get ratio => originalSize > 0 ? compressedSize / originalSize : 1.0;
  double get savedPercent => (1 - ratio) * 100;
}

class MediaCompressor {
  /// Max file sizes after compression
  static const int maxImageSizeBytes = 15 * 1024 * 1024; // 15 MB
  static const int maxVideoSizeBytes = 50 * 1024 * 1024; // 50 MB

  /// Max file sizes BEFORE compression (reject if bigger — compression unlikely to work)
  static const int maxImageInputBytes = 100 * 1024 * 1024; // 100 MB
  static const int maxVideoInputBytes = 200 * 1024 * 1024; // 200 MB

  /// Upload [f] to [ref]: putFile on mobile, putData on the web (no file
  /// system there). Returns the task so callers can follow its progress.
  static Future<UploadTask> startUpload(Reference ref, XFile f, [SettableMetadata? metadata]) async {
    if (kIsWeb) {
      final md = metadata ?? SettableMetadata();
      return ref.putData(
        await f.readAsBytes(),
        SettableMetadata(
          cacheControl: md.cacheControl,
          contentType: md.contentType ?? f.mimeType,
          customMetadata: md.customMetadata,
        ),
      );
    }
    return ref.putFile(File(f.path), metadata);
  }

  /// File extension of [f] (the web path is a blob: URL, so prefer the name).
  static String extOf(XFile f, String fallback) {
    for (final s in [f.name, f.path]) {
      final dot = s.lastIndexOf('.');
      if (dot > 0 && dot < s.length - 1) {
        final ext = s.substring(dot + 1).toLowerCase();
        if (RegExp(r'^[a-z0-9]{2,5}$').hasMatch(ext)) return ext;
      }
    }
    return fallback;
  }

  /// [startUpload] and wait for it to finish.
  static Future<TaskSnapshot> upload(Reference ref, XFile f, [SettableMetadata? metadata]) async =>
      await startUpload(ref, f, metadata);

  /// Preview of a picked (not yet uploaded) image. On the web the XFile path
  /// is a blob: URL.
  static ImageProvider imageProvider(XFile f) =>
      kIsWeb ? NetworkImage(f.path) as ImageProvider : FileImage(File(f.path));

  /// Compress an image to JPEG with good quality. Targets < 15MB.
  static Future<CompressionResult?> compressImage(XFile picked) async {
    final originalSize = await picked.length();

    if (originalSize > maxImageInputBytes) return null;

    // If already small enough, skip compression
    if (originalSize < 500 * 1024) {
      return CompressionResult(file: picked, originalSize: originalSize, compressedSize: originalSize);
    }

    if (kIsWeb) return _compressImageWeb(picked, originalSize);

    final file = File(picked.path);
    try {
      final dir = await getTemporaryDirectory();
      final targetPath = '${dir.path}/img_${DateTime.now().millisecondsSinceEpoch}.jpg';

      // Progressive quality: try 85, then 75, then 65 if still too big
      int quality = 85;
      XFile? result;

      for (int attempt = 0; attempt < 3; attempt++) {
        result = await FlutterImageCompress.compressAndGetFile(
          file.absolute.path,
          targetPath,
          quality: quality,
          minWidth: 1920,
          minHeight: 1920,
          format: CompressFormat.jpeg,
        );
        if (result == null) break;
        final size = await File(result.path).length();
        if (size <= maxImageSizeBytes) break;
        quality -= 15;
        if (quality < 40) break;
      }

      if (result == null) return null;
      final compressedSize = await File(result.path).length();

      return CompressionResult(file: XFile(result.path), originalSize: originalSize, compressedSize: compressedSize);
    } catch (e) {
      debugPrint('Image compression error: $e');
      return null;
    }
  }

  /// Web: re-encode in the browser (pica, loaded by web/index.html). Falls
  /// back to the original file if the browser can't compress it.
  static Future<CompressionResult?> _compressImageWeb(XFile picked, int originalSize) async {
    try {
      final bytes = await FlutterImageCompress.compressWithList(
        await picked.readAsBytes(),
        quality: 85,
        minWidth: 1920,
        minHeight: 1920,
        format: CompressFormat.jpeg,
      );
      if (bytes.isEmpty || bytes.length >= originalSize) {
        return CompressionResult(file: picked, originalSize: originalSize, compressedSize: originalSize);
      }
      return CompressionResult(
        file: XFile.fromData(bytes, mimeType: 'image/jpeg', name: 'img_${DateTime.now().millisecondsSinceEpoch}.jpg'),
        originalSize: originalSize,
        compressedSize: bytes.length,
      );
    } catch (e) {
      debugPrint('Web image compression error: $e');
      return CompressionResult(file: picked, originalSize: originalSize, compressedSize: originalSize);
    }
  }

  /// Compress a video with medium quality preset. Targets < 50MB.
  ///
  /// Note: video_compress always outputs H.264. If the source is already in
  /// H.265 / HEVC (modern iPhones, Pixels), transcoding to H.264 typically
  /// inflates the file because H.264 is ~30-40% less efficient. We mitigate
  /// this with two guards: (a) skip outright for files under 20 MB (well-
  /// encoded 1080p clips usually live there), and (b) compare sizes after
  /// compression and keep whichever is smaller.
  static Future<CompressionResult?> compressVideo(XFile picked) async {
    final originalSize = await picked.length();

    if (originalSize > maxVideoInputBytes) return null;

    // No video transcoding in the browser: upload as is (the caller still
    // enforces maxVideoSizeBytes).
    if (kIsWeb) {
      return CompressionResult(file: picked, originalSize: originalSize, compressedSize: originalSize);
    }
    final file = File(picked.path);

    // Sweep the PREVIOUS transcode before starting this one — never after
    // uploading this one, which would delete the file the caller is still
    // holding. video_compress leaves every output in the app's cache directory,
    // and nothing was clearing them: a salon posting videos regularly kept every
    // transcode it had ever made.
    try {
      await VideoCompress.deleteAllCache();
    } catch (_) {
      // A cache we could not clear is a disk-space matter, never a reason to
      // refuse the user their video.
    }

    // Skip threshold raised from 10 MB → 20 MB: a well-encoded 1080p video
    // (modern phone in H.265, ~3-4 Mbps) often sits between 10-20 MB. The
    // package's H.264 transcode would inflate those clips significantly.
    if (originalSize < 20 * 1024 * 1024) {
      return CompressionResult(file: picked, originalSize: originalSize, compressedSize: originalSize);
    }

    try {
      final info = await VideoCompress.compressVideo(
        file.path,
        quality: VideoQuality.Res1920x1080Quality,
        frameRate: 30, // cap 60 fps → 30 fps (~30% size cut, no visible loss for salon content)
        deleteOrigin: false,
        includeAudio: true,
      );

      // A FAILED transcode is not a refusal. This returned null, and every
      // caller reads null as "your file is too big" — so a bug in the package
      // told a user with a perfectly valid 30 MB clip that their video was
      // oversized, with nothing they could do about it. Hand back the original
      // instead; the caller still checks it against maxVideoSizeBytes, so a
      // genuinely oversized file is still refused, and for the right reason.
      if (info == null || info.file == null) {
        return CompressionResult(
          file: picked,
          originalSize: originalSize,
          compressedSize: originalSize,
        );
      }

      final compressedFile = info.file!;
      final compressedSize = await compressedFile.length();

      // Garde-fou: if compression made the file bigger (or barely changed it),
      // keep the original. This happens when the source is in an efficient
      // codec (H.265) and we re-encoded to H.264, or when the original was
      // already optimized. We require a meaningful gain (>5%) to bother.
      if (compressedSize >= originalSize * 0.95) {
        // Drop the useless compressed file from the temp dir
        try {
          await compressedFile.delete();
        } catch (_) {}
        return CompressionResult(
          file: picked,
          originalSize: originalSize,
          compressedSize: originalSize,
        );
      }

      return CompressionResult(file: XFile(compressedFile.path), originalSize: originalSize, compressedSize: compressedSize);
    } catch (e) {
      debugPrint('Video compression error: $e');
      // Same reasoning as the null-info branch above: a thrown transcode leaves
      // the source untouched and perfectly uploadable.
      return CompressionResult(
        file: picked,
        originalSize: originalSize,
        compressedSize: originalSize,
      );
    }
  }

  /// Show an overlay during compression. Returns a function to dismiss it.
  static OverlayEntry showCompressionOverlay(BuildContext context, {required bool isVideo}) {
    final overlay = OverlayEntry(
      builder: (_) => Container(
        color: Colors.black54,
        child: Center(
          child: Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 16),
                Text(
                  isVideo ? 'Optimisation de la vidéo...' : 'Optimisation de l\'image...',
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Cela peut prendre quelques secondes',
                  style: TextStyle(fontSize: 12, color: Colors.grey),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    Overlay.of(context).insert(overlay);
    return overlay;
  }

  /// Show an error dialog for oversized files (either before or after compression).
  static Future<void> showSizeErrorDialog(BuildContext context, {required bool isVideo, required bool afterCompression}) {
    final limit = isVideo ? '50 MB' : '15 MB';
    final mediaLabel = isVideo ? 'vidéo' : 'image';
    return showDialog(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        icon: const Icon(Icons.warning_amber_rounded, color: Colors.orange, size: 48),
        title: const Text('Fichier trop volumineux'),
        content: Text(
          afterCompression
              ? 'Même après optimisation, la $mediaLabel dépasse la limite de $limit. Choisis un fichier plus petit.'
              : 'La $mediaLabel est trop volumineuse. Choisis un fichier plus petit.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }
}
