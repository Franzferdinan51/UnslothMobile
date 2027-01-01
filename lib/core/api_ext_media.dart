import 'dart:typed_data';

import 'api_client.dart';

/// Media-library calls not in [StudioApi], built on its public verbs.
///
/// Verified against the live OpenAPI on this host:
/// - `PATCH /api/library/items` body `{id, name?, favorite?, folderId?}`
///   (required: `id`).
/// - `GET /api/library/favorites` -> `{ids: [...]}`.
/// - `GET /api/library/items/peaks?id=...` (audio waveform peaks).
/// - `POST /api/library/items/opened` body `{id}`.
/// - `GET /api/library/items/download?id=...` (raw bytes; `token` query is
///   optional — [StudioApi.fetchBytes] sends the Authorization header).
extension MediaApiExt on StudioApi {
  /// PATCH /api/library/items — rename, favourite or move an item.
  Future<Map<String, dynamic>> patchLibraryItem({
    required String id,
    bool? favorite,
    String? name,
    String? folderId,
  }) async {
    final body = <String, dynamic>{'id': id};
    if (favorite != null) body['favorite'] = favorite;
    if (name != null) body['name'] = name;
    if (folderId != null) body['folderId'] = folderId;
    final j = await patch('/api/library/items', body);
    return j is Map ? Map<String, dynamic>.from(j) : <String, dynamic>{};
  }

  /// GET /api/library/favorites -> the ids of favourited items.
  Future<List<String>> libraryFavorites() async {
    final j = await get('/api/library/favorites');
    if (j is Map && j['ids'] is List) {
      return (j['ids'] as List).map((e) => '$e').toList();
    }
    return const [];
  }

  /// GET /api/library/items/peaks?id=... — waveform peaks for an audio item.
  Future<Map<String, dynamic>> libraryPeaks(String id) async {
    final j = await get('/api/library/items/peaks', query: {'id': id});
    return j is Map ? Map<String, dynamic>.from(j) : <String, dynamic>{};
  }

  /// POST /api/library/items/opened — record that an item was opened.
  Future<void> markLibraryOpened(String id) async {
    await post('/api/library/items/opened', {'id': id});
  }

  /// Raw bytes of a library item via the download endpoint (auth header).
  Future<Uint8List> libraryDownloadBytes(String id) =>
      fetchBytes('/api/library/items/download?id=${Uri.encodeQueryComponent(id)}');
}

/// Coarse kind of a `/api/library` item, from its `contentType`
/// (id prefix as fallback). One of: `image`, `video`, `audio`, `model`, `other`.
String libraryKindOf(Map<String, dynamic> m) {
  final ct = (m['contentType'] ?? '').toString();
  if (ct.startsWith('image/')) return 'image';
  if (ct.startsWith('video/')) return 'video';
  if (ct.startsWith('audio/')) return 'audio';
  if (ct == 'application/x-unsloth-model') return 'model';
  final prefix = (m['id'] ?? '').toString().split(':').first;
  switch (prefix) {
    case 'image':
    case 'video':
    case 'audio':
      return prefix;
    default:
      return 'other';
  }
}
