import 'package:supabase_flutter/supabase_flutter.dart';

/// Helper untuk mengakses dokumen privat (KTP/SIM/STNK/e-POD) melalui Signed URL.
/// Mendukung format path baru (`bucket::uid/file.jpg` atau `uid/file.jpg`)
/// maupun URL public lama (`.../storage/v1/object/public/<bucket>/<path>`).
Future<String?> resolvePrivateStorageUrl(
  SupabaseClient supabase,
  String rawValue, {
  String defaultBucket = 'stnk_documents',
  int expiresInSeconds = 3600,
}) async {
  final value = rawValue.trim();
  if (value.isEmpty) return null;

  String bucket = defaultBucket;
  String path = value;

  if (value.contains('::')) {
    final idx = value.indexOf('::');
    bucket = value.substring(0, idx).trim();
    path = value.substring(idx + 2).trim();
  } else if (value.startsWith('http://') || value.startsWith('https://')) {
    final publicMarker = '/storage/v1/object/public/';
    final markerIdx = value.indexOf(publicMarker);
    if (markerIdx == -1) {
      // Sudah berupa signed URL atau URL eksternal biasa
      return value;
    }
    final rest = value.substring(markerIdx + publicMarker.length);
    final slashIdx = rest.indexOf('/');
    if (slashIdx <= 0) return value;
    bucket = rest.substring(0, slashIdx);
    path = rest.substring(slashIdx + 1);
  }

  try {
    return await supabase.storage
        .from(bucket)
        .createSignedUrl(path, expiresInSeconds);
  } catch (_) {
    return value.startsWith('http') ? value : null;
  }
}
