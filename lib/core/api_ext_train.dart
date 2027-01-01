import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import 'api_client.dart';
import 'models.dart';

/// Training / export / dataset endpoints that extend `StudioApi` without touching
/// the shared client class.
extension TrainStudioExt on StudioApi {
  /// Fetches every training run across pages (server defaults to 50 per page).
  Future<List<TrainRun>> allTrainRuns({int pageSize = 100, int maxRuns = 1000}) async {
    final out = <TrainRun>[];
    var offset = 0;
    while (out.length < maxRuns) {
      final j = await get('/api/train/runs', query: {'limit': pageSize, 'offset': offset});
      if (j is! Map || j['runs'] is! List) break;
      final list = j['runs'] as List;
      for (final r in list) {
        if (r is Map) out.add(TrainRun.fromJson(Map<String, dynamic>.from(r)));
      }
      if (list.length < pageSize) break;
      offset += list.length;
    }
    return out;
  }

  /// Full run record: `{run: {...}, config: {...}, metrics: {...}}`.
  Future<Map<String, dynamic>> trainRunDetail(String runId) async {
    final j = await get('/api/train/runs/${Uri.encodeComponent(runId)}');
    return j is Map ? Map<String, dynamic>.from(j) : <String, dynamic>{};
  }

  /// Live GPU / accelerator telemetry (`/api/train/hardware`).
  Future<Map<String, dynamic>> trainHardware() async {
    final j = await get('/api/train/hardware');
    return j is Map ? Map<String, dynamic>.from(j) : <String, dynamic>{};
  }

  /// Clears a stuck / error training state on the server (`POST /api/train/reset`).
  Future<void> resetTrainingState() async {
    await post('/api/train/reset', <String, dynamic>{});
  }

  /// Starts training and checks the returned job status payload (`error` -> throws).
  Future<Map<String, dynamic>> startTrainingChecked(Map<String, dynamic> config) async {
    final body = Map<String, dynamic>.from(config);
    body.putIfAbsent('start_request_id', () {
      final r = Random().nextInt(0xFFFFFF).toRadixString(16);
      return 'mob_${DateTime.now().millisecondsSinceEpoch}_$r';
    });
    final res = await post('/api/train/start', body, const Duration(seconds: 120));
    final m = res is Map ? Map<String, dynamic>.from(res) : <String, dynamic>{};
    if (m['status'] == 'error') {
      final msg = (m['error'] ?? m['message'] ?? 'Training start was rejected').toString();
      throw StudioApiException(msg, status: 400);
    }
    return m;
  }

  Future<Map<String, dynamic>> trainTokenPreview(Map<String, dynamic> body) async {
    final j = await post('/api/train/token-preview', body, const Duration(minutes: 3));
    return j is Map ? Map<String, dynamic>.from(j) : <String, dynamic>{'result': j};
  }

  // ---- Datasets (hub endpoints — the old /api/datasets/local only returns recipes) ----

  Future<List<DatasetItem>> hubLocalDatasets() async {
    final j = await get('/api/hub/datasets/local');
    final out = <DatasetItem>[];
    if (j is Map && j['datasets'] is List) {
      for (final d in j['datasets'] as List) {
        if (d is Map) out.add(DatasetItem.fromJson(Map<String, dynamic>.from(d)));
      }
    }
    return out;
  }

  /// Uploads a JSONL / JSON / CSV / text dataset file to the server's local datasets.
  Future<Map<String, dynamic>> uploadHubDataset(String fileName, List<int> bytes) async {
    final req = http.MultipartRequest('POST', Uri.parse('$baseUrl/api/hub/datasets/upload'))
      ..headers.addAll({'Authorization': 'Bearer $token', 'Accept': 'application/json'})
      ..files.add(http.MultipartFile.fromBytes('file', bytes, filename: fileName));
    final streamed = await req.send().timeout(const Duration(minutes: 5));
    final body = await streamed.stream.bytesToString();
    if (streamed.statusCode >= 200 && streamed.statusCode < 300) {
      final j = jsonDecode(body.isEmpty ? '{}' : body);
      return j is Map ? Map<String, dynamic>.from(j) : <String, dynamic>{'result': j};
    }
    var detail = body;
    try {
      final j = jsonDecode(body);
      if (j is Map && j['detail'] != null) detail = j['detail'].toString();
    } catch (_) {}
    throw StudioApiException(detail.isEmpty ? 'Dataset upload failed (${streamed.statusCode})' : detail, status: streamed.statusCode);
  }

  // ---- Export ----

  Future<Map<String, dynamic>> exportRun(Map<String, dynamic> body) async {
    final j = await post('/api/export/run', body, const Duration(seconds: 120));
    return j is Map ? Map<String, dynamic>.from(j) : <String, dynamic>{};
  }

  Future<void> exportCancel({String? opId}) async {
    await post('/api/export/cancel', opId != null && opId.isNotEmpty ? {'expected_op_id': opId} : <String, dynamic>{});
  }

  /// Returns `{entries: [...], cursor: int, active: bool}`.
  Future<Map<String, dynamic>> exportLogsSince({int? since}) async {
    final j = await get('/api/export/logs', query: since != null ? {'since': since} : null);
    return j is Map ? Map<String, dynamic>.from(j) : <String, dynamic>{'entries': const []};
  }

  /// Lists on-disk training checkpoints grouped by run folder.
  Future<Map<String, dynamic>> exportCheckpoints() async {
    final j = await get('/api/models/checkpoints');
    return j is Map ? Map<String, dynamic>.from(j) : <String, dynamic>{};
  }

  // ---- Diffusion / Image LoRA training ----

  Future<Map<String, dynamic>> diffusionStatus() async {
    final j = await get('/api/train/diffusion/status');
    return j is Map ? Map<String, dynamic>.from(j) : <String, dynamic>{};
  }

  Future<Map<String, dynamic>> diffusionInfo() async {
    final j = await get('/api/train/diffusion/info');
    return j is Map ? Map<String, dynamic>.from(j) : <String, dynamic>{};
  }

  Future<List<Map<String, dynamic>>> diffusionRuns() async {
    final j = await get('/api/train/diffusion/runs');
    final list = j is Map ? j['runs'] : null;
    if (list is! List) return [];
    return [for (final e in list) if (e is Map) Map<String, dynamic>.from(e)];
  }

  Future<Map<String, dynamic>> diffusionStart(Map<String, dynamic> body) async {
    final j = await post('/api/train/diffusion/start', body, const Duration(minutes: 3));
    return j is Map ? Map<String, dynamic>.from(j) : <String, dynamic>{};
  }

  Future<void> diffusionStop() async {
    await post('/api/train/diffusion/stop', <String, dynamic>{});
  }

  Future<List<String>> diffusionDatasetImageNames(String datasetName) async {
    final j = await get('/api/train/diffusion/dataset/${Uri.encodeComponent(datasetName)}/images');
    final out = <String>[];
    final list = j is List ? j : (j is Map ? (j['images'] ?? j['items'] ?? j['files']) : null);
    if (list is List) {
      for (final e in list) {
        if (e is String) {
          out.add(e);
        } else if (e is Map) {
          final n = e['filename'] ?? e['name'] ?? e['file_name'] ?? e['path'];
          if (n != null) out.add(n.toString().split('/').last);
        }
      }
    }
    return out;
  }

  String diffusionImageUrl(String datasetName, String filename) =>
      '$baseUrl/api/train/diffusion/dataset/${Uri.encodeComponent(datasetName)}/image/${Uri.encodeComponent(filename)}';

  Future<Map<String, dynamic>> diffusionUploadImages(
    String datasetName,
    List<({String name, List<int> bytes})> files,
  ) async {
    final req = http.MultipartRequest('POST', Uri.parse('$baseUrl/api/train/diffusion/dataset'))
      ..headers.addAll({'Authorization': 'Bearer $token', 'Accept': 'application/json'})
      ..fields['name'] = datasetName;
    for (final f in files) {
      req.files.add(http.MultipartFile.fromBytes('files', f.bytes, filename: f.name));
    }
    final streamed = await req.send().timeout(const Duration(minutes: 5));
    final body = await streamed.stream.bytesToString();
    if (streamed.statusCode >= 200 && streamed.statusCode < 300) {
      final j = jsonDecode(body.isEmpty ? '{}' : body);
      return j is Map ? Map<String, dynamic>.from(j) : <String, dynamic>{'result': j};
    }
    var detail = body;
    try {
      final j = jsonDecode(body);
      if (j is Map && j['detail'] != null) detail = j['detail'].toString();
    } catch (_) {}
    throw StudioApiException(detail.isEmpty ? 'Image upload failed (${streamed.statusCode})' : detail, status: streamed.statusCode);
  }

  Future<Map<String, dynamic>> diffusionImportExample(String exampleId, {String? name}) async {
    final j = await post('/api/train/diffusion/dataset/import-example', {
      'id': exampleId,
      if (name != null && name.isNotEmpty) 'name': name,
    }, const Duration(minutes: 10));
    return j is Map ? Map<String, dynamic>.from(j) : <String, dynamic>{};
  }

  Future<List<Map<String, dynamic>>> diffusionDatasetExamples() async {
    final j = await get('/api/train/diffusion/dataset-examples');
    final list = j is Map ? j['examples'] : null;
    if (list is! List) return [];
    return [for (final e in list) if (e is Map) Map<String, dynamic>.from(e)];
  }
}
