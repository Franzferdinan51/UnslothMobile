import 'api_client.dart';

/// Safe numeric coercion for server JSON: numbers, numeric strings, and
/// null/missing all handled without `as num` casts.
num? asNum(Object? v) {
  if (v is num) return v;
  if (v is String) return num.tryParse(v.trim());
  return null;
}

/// Normalise a download-progress payload to a 0..1 fraction.
///
/// The server reports `progress` as a 0..1 fraction in practice, but some
/// payloads carry a 0..100 `percent`. Values above 1 are treated as percent.
double downloadProgress01(Map<String, dynamic> d) {
  final raw = asNum(d['progress']) ?? asNum(d['percent']) ?? asNum(d['progress_pct']);
  if (raw == null) {
    final done = asNum(d['downloaded_bytes']) ?? asNum(d['completed_bytes']) ?? asNum(d['downloaded']) ?? asNum(d['bytes_downloaded']);
    final total = asNum(d['expected_bytes']) ?? asNum(d['total_bytes']) ?? asNum(d['total']) ?? asNum(d['size_bytes']);
    if (done != null && total != null && total > 0) {
      return (done / total).clamp(0.0, 1.0).toDouble();
    }
    return 0;
  }
  if (raw > 1) return (raw / 100).clamp(0.0, 1.0).toDouble();
  return raw.clamp(0.0, 1.0).toDouble();
}

/// Human-readable byte count (decimal units, matching Fmt.bytes style).
String formatBytes(num? v) {
  if (v == null) return '—';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var n = v.toDouble();
  var i = 0;
  while (n >= 1000 && i < units.length - 1) {
    n /= 1000;
    i++;
  }
  return '${n.toStringAsFixed(n >= 100 ? 0 : n >= 10 ? 1 : 2)} ${units[i]}';
}

/// "12.3 MB / 1.2 GB · 45%" style summary for a download payload.
String downloadSummary(Map<String, dynamic> d) {
  final done = asNum(d['downloaded_bytes']) ?? asNum(d['completed_bytes']) ?? asNum(d['downloaded']) ?? asNum(d['bytes_downloaded']);
  final total = asNum(d['expected_bytes']) ?? asNum(d['total_bytes']) ?? asNum(d['total']) ?? asNum(d['size_bytes']);
  final pct = (downloadProgress01(d) * 100).toStringAsFixed(0);
  if (done != null && total != null) return '${formatBytes(done)} / ${formatBytes(total)} · $pct%';
  if (done != null) return '${formatBytes(done)} · $pct%';
  return '$pct%';
}

/// Speed in bytes/second from common field names, if the server reports one.
num? downloadSpeedBps(Map<String, dynamic> d) {
  for (final k in ['speed_bps', 'bytes_per_second', 'speed_bytes_per_sec', 'download_speed_bps', 'speed']) {
    final v = asNum(d[k]);
    if (v != null && v > 0) return v;
  }
  return null;
}

extension ModelsApi on StudioApi {
  /// Configured local scan folders. Falls back to the hub route on 404.
  Future<List<Map<String, dynamic>>> fetchScanFolders() async {
    try {
      return _mapList(await get('/api/models/scan-folders'));
    } on StudioApiException catch (e) {
      if (e.status != 404) rethrow;
      return _mapList(await get('/api/hub/scan-folders'));
    }
  }

  Future<Map<String, dynamic>> addScanFolder(String path, {bool recursive = false}) async {
    try {
      return _asMap(await post('/api/models/scan-folders', {'path': path, 'recursive': recursive}));
    } on StudioApiException catch (e) {
      if (e.status != 404) rethrow;
      return _asMap(await post('/api/hub/scan-folders', {'path': path, 'recursive': recursive}));
    }
  }

  Future<List<Map<String, dynamic>>> fetchRecommendedFolders() async {
    try {
      return _mapList(await get('/api/models/recommended-folders'));
    } on StudioApiException catch (e) {
      if (e.status == 404) return const [];
      rethrow;
    }
  }

  /// Models cached on disk (hub route first, models route as fallback).
  Future<List<Map<String, dynamic>>> fetchCachedModels() async {
    try {
      return _mapList(await get('/api/hub/cached-models'));
    } on StudioApiException catch (e) {
      if (e.status != 404) rethrow;
      return _mapList(await get('/api/models/cached-models'));
    }
  }

  /// Live progress for one in-flight download. Returns null when the server
  /// has no progress record (404) rather than throwing.
  Future<Map<String, dynamic>?> fetchDownloadProgress(String repoId) async {
    try {
      final j = await get('/api/hub/download-progress', query: {'repo_id': repoId});
      if (j is Map) return Map<String, dynamic>.from(j);
      return null;
    } on StudioApiException catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  static List<Map<String, dynamic>> _mapList(dynamic j) {
    if (j is Map) {
      for (final k in ['folders', 'scan_folders', 'items', 'models', 'cached_models', 'data']) {
        final v = j[k];
        if (v is List) return v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      }
      return const [];
    }
    if (j is List) return j.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    return const [];
  }

  static Map<String, dynamic> _asMap(dynamic j) {
    if (j is Map) return Map<String, dynamic>.from(j);
    throw StudioApiException('Unexpected response from server');
  }
}
