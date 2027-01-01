import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';

/// Extra RAG calls on top of [StudioApi]'s public get/post/delete methods.
/// Response shapes were probed live against Unsloth Studio:
///   GET    /api/rag/knowledge-bases            -> {"knowledgeBases": [...]}
///   POST   /api/rag/knowledge-bases            -> {"id": ..., "name": ...}
///   DELETE /api/rag/knowledge-bases/{kb_id}    -> {"ok": true}
///   GET    /api/rag/knowledge-bases/{kb_id}/documents -> {"documents": [...]}
///   DELETE /api/rag/documents/{document_id}    -> (404 "Document not found" for a dummy id)
///   POST   /api/rag/search {"query", "kb_id"}  -> {"results": [...]}
extension KnowledgeApi on StudioApi {
  Future<List<Map<String, dynamic>>> fetchKnowledgeBases() async {
    final j = await get('/api/rag/knowledge-bases');
    return _mapList(j, const ['knowledgeBases', 'knowledge_bases', 'items', 'data']);
  }

  Future<Map<String, dynamic>> createKnowledgeBase(String name, String? description) async {
    final body = <String, dynamic>{'name': name};
    if (description != null && description.trim().isNotEmpty) {
      body['description'] = description.trim();
    }
    final j = await post('/api/rag/knowledge-bases', body);
    return j is Map ? Map<String, dynamic>.from(j) : <String, dynamic>{};
  }

  Future<void> deleteKnowledgeBase(String kbId) async {
    await delete('/api/rag/knowledge-bases/$kbId');
  }

  Future<List<Map<String, dynamic>>> fetchKbDocuments(String kbId) async {
    final j = await get('/api/rag/knowledge-bases/$kbId/documents');
    return _mapList(j, const ['documents', 'items', 'data']);
  }

  Future<void> deleteDocument(String documentId) async {
    await delete('/api/rag/documents/$documentId');
  }

  Future<List<Map<String, dynamic>>> searchKnowledgeBase(
    String query,
    String? kbId, {
    int topK = 10,
    double? minScore,
  }) async {
    final body = <String, dynamic>{'query': query, 'top_k': topK};
    if (kbId != null && kbId.isNotEmpty) body['kb_id'] = kbId;
    if (minScore != null) body['min_score'] = minScore;
    final j = await post('/api/rag/search', body);
    return _mapList(j, const ['results', 'hits', 'items', 'data']);
  }

  /// Upload a document file to a knowledge base (multipart). Returns the
  /// server response map, which may carry a `job_id` for indexing.
  Future<Map<String, dynamic>> uploadDocument(
    String kbId,
    String filename,
    List<int> bytes, {
    bool ocr = false,
    bool caption = false,
  }) async {
    final req = http.MultipartRequest(
      'POST',
      Uri.parse('$baseUrl/api/rag/knowledge-bases/$kbId/documents'),
    );
    req.headers['Authorization'] = 'Bearer $token';
    req.files.add(http.MultipartFile.fromBytes('file', bytes, filename: filename));
    req.fields['ocr'] = '$ocr';
    req.fields['caption'] = '$caption';
    final streamed = await req.send().timeout(const Duration(minutes: 5));
    final body = await streamed.stream.bytesToString();
    if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
      throw StudioApiException(_errorMessage(body, streamed.statusCode), status: streamed.statusCode);
    }
    if (body.isEmpty) return <String, dynamic>{};
    final decoded = _tryDecodeJson(body);
    return decoded is Map ? Map<String, dynamic>.from(decoded) : <String, dynamic>{};
  }

  Future<void> retryDocument(String documentId, {bool? ocr, bool? caption}) async {
    final body = <String, dynamic>{};
    if (ocr != null) body['ocr'] = ocr;
    if (caption != null) body['caption'] = caption;
    await post('/api/rag/documents/$documentId/retry', body);
  }

  Future<Map<String, dynamic>> fetchJob(String jobId) async {
    final j = await get('/api/rag/jobs/$jobId');
    if (j is Map) return Map<String, dynamic>.from(j);
    throw StudioApiException('Unexpected job response from server');
  }

  static String _errorMessage(String body, int status) {
    final decoded = _tryDecodeJson(body);
    if (decoded is Map) {
      for (final k in ['detail', 'message', 'error']) {
        final v = decoded[k];
        if (v != null && v.toString().isNotEmpty) return v.toString();
      }
    }
    return 'Server returned $status';
  }

  static dynamic _tryDecodeJson(String body) {
    try {
      return jsonDecode(body);
    } catch (_) {
      return null;
    }
  }
}

List<Map<String, dynamic>> _mapList(dynamic j, List<String> keys) {
  if (j is List) {
    return [for (final e in j) if (e is Map) Map<String, dynamic>.from(e)];
  }
  if (j is Map) {
    for (final k in keys) {
      final v = j[k];
      if (v is List) {
        return [for (final e in v) if (e is Map) Map<String, dynamic>.from(e)];
      }
    }
  }
  return const [];
}

String _str(Map<String, dynamic> m, List<String> keys, [String fallback = '']) {
  for (final k in keys) {
    final v = m[k];
    if (v != null && v.toString().isNotEmpty) return v.toString();
  }
  return fallback;
}

num? _num(Map<String, dynamic> m, List<String> keys) {
  for (final k in keys) {
    final v = m[k];
    if (v is num) return v;
    if (v is String) {
      final parsed = num.tryParse(v);
      if (parsed != null) return parsed;
    }
  }
  return null;
}

class KnowledgePage extends StatefulWidget {
  const KnowledgePage({super.key});

  @override
  State<KnowledgePage> createState() => _KnowledgePageState();
}

class _KnowledgePageState extends State<KnowledgePage> {
  List<Map<String, dynamic>> _bases = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final api = context.read<AppState>().api;
    if (api == null) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Not connected';
      });
      return;
    }
    try {
      final list = await api.fetchKnowledgeBases();
      if (!mounted) return;
      setState(() {
        _bases = list;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e is StudioApiException ? e.message : 'Failed to load: $e';
      });
    }
  }

  Future<void> _testRetrieval() async {
    final api = context.read<AppState>().api;
    if (api == null) return;
    await showStudioSheet<void>(
      scroll: true,
      context: context,
      builder: (_) => _TestRetrievalSheet(bases: _bases),
    );
  }

  Future<void> _create() async {
    final result = await showStudioSheet<Map<String, dynamic>>(
      context: context,
      scroll: true,
      builder: (_) => const _CreateKbSheet(),
    );
    if (result != null && mounted) {
      toast(context, 'Knowledge base created');
      await _refresh();
    }
  }

  Future<void> _delete(Map<String, dynamic> kb) async {
    final id = _str(kb, const ['id', 'kb_id', 'kbId']);
    final name = _str(kb, const ['name', 'title'], 'Untitled');
    if (id.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete knowledge base?'),
        content: Text('“$name” and its documents will be removed from the server.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    if (!mounted) return;
    final api = context.read<AppState>().api;
    if (api == null) return;
    try {
      await api.deleteKnowledgeBase(id);
      if (!mounted) return;
      toast(context, 'Deleted “$name”');
      await _refresh();
    } catch (e) {
      if (!mounted) return;
      toast(context, e is StudioApiException ? e.message : 'Delete failed: $e');
    }
  }

  void _openDetail(Map<String, dynamic> kb) {
    final id = _str(kb, const ['id', 'kb_id', 'kbId']);
    if (id.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _KbDetailPage(kb: kb),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Knowledge'),
        actions: [
          IconButton(
            icon: const Icon(Icons.search_rounded),
            tooltip: 'Test retrieval',
            onPressed: _testRetrieval,
          ),
          IconButton(
            icon: const Icon(Icons.add_rounded),
            tooltip: 'New knowledge base',
            onPressed: _create,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: ErrorBox(_error!, onRetry: _refresh),
                )
              : _bases.isEmpty
                  ? EmptyState(
                      icon: Icons.collections_bookmark_outlined,
                      title: 'No knowledge bases yet',
                      message: 'Create a knowledge base to index documents you can search from chat.',
                      action: FilledButton.icon(
                        onPressed: _create,
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: const Text('New knowledge base'),
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _refresh,
                      child: ListView(
                        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                        children: [
                          const SectionHeader('Knowledge bases'),
                          for (final kb in _bases)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: _KbCard(kb: kb, onTap: () => _openDetail(kb), onDelete: () => _delete(kb)),
                            ),
                        ],
                      ),
                    ),
    );
  }
}

class _KbCard extends StatelessWidget {
  final Map<String, dynamic> kb;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  const _KbCard({required this.kb, required this.onTap, required this.onDelete});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final name = _str(kb, const ['name', 'title'], 'Untitled');
    final description = _str(kb, const ['description', 'desc']);
    final docCount = _num(kb, const ['document_count', 'documentCount', 'documents_count', 'count']);
    return StudioCard(
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: 0.11),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.collections_bookmark_outlined, size: 19, color: scheme.primary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 3),
                Text(
                  description.isNotEmpty
                      ? description
                      : docCount != null
                          ? '$docCount documents'
                          : _str(kb, const ['id', 'kb_id', 'kbId']),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.55)),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline_rounded, size: 20),
            tooltip: 'Delete',
            onPressed: onDelete,
          ),
          Icon(Icons.chevron_right_rounded, color: scheme.onSurface.withValues(alpha: 0.35)),
        ],
      ),
    );
  }
}

class _KbDetailPage extends StatefulWidget {
  final Map<String, dynamic> kb;
  const _KbDetailPage({required this.kb});

  @override
  State<_KbDetailPage> createState() => _KbDetailPageState();
}

class _KbDetailPageState extends State<_KbDetailPage> {
  List<Map<String, dynamic>> _documents = [];
  List<Map<String, dynamic>> _results = [];
  bool _loading = true;
  bool _searching = false;
  bool _searched = false;
  bool _uploading = false;
  String? _error;
  String? _searchError;
  Timer? _jobPoll;
  final _queryController = TextEditingController();

  String get _kbId => _str(widget.kb, const ['id', 'kb_id', 'kbId']);

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _jobPoll?.cancel();
    _queryController.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final api = context.read<AppState>().api;
    if (api == null || _kbId.isEmpty) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Not connected';
      });
      return;
    }
    try {
      final docs = await api.fetchKbDocuments(_kbId);
      if (!mounted) return;
      setState(() {
        _documents = docs;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e is StudioApiException ? e.message : 'Failed to load: $e';
      });
    }
  }

  Future<void> _search() async {
    final q = _queryController.text.trim();
    if (q.isEmpty || _kbId.isEmpty) return;
    final api = context.read<AppState>().api;
    if (api == null) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _searching = true;
      _searched = true;
      _results = [];
      _searchError = null;
    });
    try {
      final hits = await api.searchKnowledgeBase(q, _kbId);
      if (!mounted) return;
      setState(() {
        _results = hits;
        _searching = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _searching = false;
        _searchError = e is StudioApiException ? e.message : 'Search failed: $e';
      });
    }
  }

  Future<void> _upload() async {
    final api = context.read<AppState>().api;
    if (api == null || _kbId.isEmpty || _uploading) return;
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['pdf', 'txt', 'md', 'csv', 'json', 'html', 'htm', 'docx', 'png', 'jpg', 'jpeg', 'webp'],
    );
    if (file == null || !mounted) return;
    final bytes = await file.readAsBytes();
    if (!mounted) return;
    if (bytes.isEmpty) {
      toast(context, 'Could not read the selected file');
      return;
    }
    setState(() => _uploading = true);
    try {
      final resp = await api.uploadDocument(_kbId, file.name, bytes);
      if (!mounted) return;
      toast(context, 'Document uploaded — indexing…');
      await _refresh();
      final jobId = _str(resp, const ['job_id', 'jobId', 'id']);
      if (jobId.isNotEmpty) _pollJob(jobId);
    } catch (e) {
      if (!mounted) return;
      toast(context, e is StudioApiException ? e.message : 'Upload failed: $e');
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  /// Poll an indexing job until it reaches a terminal state, then refresh
  /// the document list. Stops on dispose (timer cancelled) and on any
  /// terminal status or fetch error.
  void _pollJob(String jobId) {
    _jobPoll?.cancel();
    _jobPoll = Timer.periodic(const Duration(seconds: 2), (_) async {
      final api = context.read<AppState>().api;
      if (api == null || !mounted) {
        _jobPoll?.cancel();
        return;
      }
      try {
        final job = await api.fetchJob(jobId);
        if (!mounted) return;
        final status = _str(job, const ['status', 'state']).toLowerCase();
        if (const ['done', 'completed', 'complete', 'success', 'succeeded', 'failed', 'error', 'cancelled', 'canceled'].contains(status)) {
          _jobPoll?.cancel();
          await _refresh();
        }
      } catch (_) {
        _jobPoll?.cancel();
      }
    });
  }

  Future<void> _retryDocument(Map<String, dynamic> doc) async {
    final api = context.read<AppState>().api;
    if (api == null) return;
    final id = _str(doc, const ['id', 'document_id', 'documentId']);
    if (id.isEmpty) return;
    try {
      await api.retryDocument(id);
      if (!mounted) return;
      toast(context, 'Re-indexing started');
      await _refresh();
    } catch (e) {
      if (!mounted) return;
      toast(context, e is StudioApiException ? e.message : 'Retry failed: $e');
    }
  }

  Future<void> _deleteDocument(Map<String, dynamic> doc) async {
    final id = _str(doc, const ['id', 'document_id', 'documentId']);
    final name = _str(doc, const ['name', 'title', 'filename', 'file_name', 'fileName'], 'this document');
    if (id.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete document?'),
        content: Text('“$name” will be removed from this knowledge base.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    if (!mounted) return;
    final api = context.read<AppState>().api;
    if (api == null) return;
    try {
      await api.deleteDocument(id);
      if (!mounted) return;
      toast(context, 'Document deleted');
      await _refresh();
    } catch (e) {
      if (!mounted) return;
      toast(context, e is StudioApiException ? e.message : 'Delete failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final name = _str(widget.kb, const ['name', 'title'], 'Knowledge base');
    return Scaffold(
      appBar: AppBar(title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null && _documents.isEmpty && !_searched
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: ErrorBox(_error!, onRetry: _refresh),
                )
              : RefreshIndicator(
                  onRefresh: _refresh,
                  child: ListView(
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _queryController,
                              textInputAction: TextInputAction.search,
                              onSubmitted: (_) => _search(),
                              decoration: const InputDecoration(
                                hintText: 'Search this knowledge base…',
                                prefixIcon: Icon(Icons.search_rounded, size: 20),
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            height: 46,
                            child: FilledButton(
                              onPressed: _searching ? null : _search,
                              child: _searching
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(strokeWidth: 2),
                                    )
                                  : const Text('Search'),
                            ),
                          ),
                        ],
                      ),
                      if (_searching)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 28),
                          child: Center(child: CircularProgressIndicator()),
                        )
                      else if (_searchError != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: ErrorBox(_searchError!, onRetry: _search),
                        )
                      else if (_searched)
                        _buildResults(scheme)
                      else
                        Padding(
                          padding: const EdgeInsets.only(top: 14),
                          child: Text(
                            'Search returns scored snippets from this knowledge base.',
                            style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.5)),
                          ),
                        ),
                      Row(
                        children: [
                          const Expanded(child: SectionHeader('Documents')),
                          OutlinedButton.icon(
                            onPressed: _uploading ? null : _upload,
                            icon: _uploading
                                ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                                : const Icon(Icons.upload_rounded, size: 16),
                            label: const Text('Upload'),
                          ),
                        ],
                      ),
                      if (_documents.isEmpty)
                        const EmptyState(
                          icon: Icons.description_outlined,
                          title: 'No documents yet',
                          message: 'Upload documents to index them for search.',
                        )
                      else
                        for (final doc in _documents)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: _DocumentCard(
                              doc: doc,
                              onDelete: () => _deleteDocument(doc),
                              onRetry: () => _retryDocument(doc),
                            ),
                          ),
                    ],
                  ),
                ),
    );
  }

  Widget _buildResults(ColorScheme scheme) {
    if (_results.isEmpty) {
      return const Padding(
        padding: EdgeInsets.only(top: 16),
        child: EmptyState(icon: Icons.search_off_rounded, title: 'No matches', message: 'Try different words.'),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 6),
        for (final r in _results)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: StudioCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _str(r, const ['document_name', 'name', 'title', 'filename', 'file_name'], 'Snippet'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                        ),
                      ),
                      if (_num(r, const ['score', 'relevance', 'similarity']) != null)
                        StatusPill(
                          label: _scoreLabel(_num(r, const ['score', 'relevance', 'similarity'])!),
                          color: scheme.primary,
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _str(r, const ['text', 'content', 'snippet', 'chunk_text', 'chunk', 'body']),
                    style: TextStyle(fontSize: 13, height: 1.4, color: scheme.onSurface.withValues(alpha: 0.8)),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// Scores arrive as 0..1 fractions on this server; values above 1 are
/// shown raw instead of being multiplied into a >100% label.
String _scoreLabel(num score) {
  if (score <= 1) return '${(score * 100).toStringAsFixed(1)}%';
  return score.toStringAsFixed(2);
}

bool _needsRetry(String status) {
  final s = status.toLowerCase();
  return s.contains('error') || s.contains('fail') || s.contains('pending') || s.contains('queued') || s.contains('processing');
}

class _DocumentCard extends StatelessWidget {
  final Map<String, dynamic> doc;
  final VoidCallback onDelete;
  final VoidCallback onRetry;

  const _DocumentCard({required this.doc, required this.onDelete, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final name = _str(doc, const ['name', 'title', 'filename', 'file_name', 'fileName'], 'Document');
    final status = _str(doc, const ['status', 'state']);
    final size = _num(doc, const ['size', 'size_bytes', 'bytes']);
    return StudioCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: 0.11),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.description_outlined, size: 18, color: scheme.primary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
                if (status.isNotEmpty || size != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      [
                        if (status.isNotEmpty) status,
                        if (size != null) Fmt.bytes(size),
                      ].join('   ·   '),
                      style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.55)),
                    ),
                  ),
              ],
            ),
          ),
          if (_needsRetry(status))
            IconButton(
              icon: const Icon(Icons.refresh_rounded, size: 20),
              tooltip: 'Retry indexing',
              onPressed: onRetry,
            ),
          IconButton(
            icon: const Icon(Icons.delete_outline_rounded, size: 20),
            tooltip: 'Delete document',
            onPressed: onDelete,
          ),
        ],
      ),
    );
  }
}

class _CreateKbSheet extends StatefulWidget {
  const _CreateKbSheet();

  @override
  State<_CreateKbSheet> createState() => _CreateKbSheetState();
}

class _CreateKbSheetState extends State<_CreateKbSheet> {
  final _nameController = TextEditingController();
  final _descController = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _nameController.dispose();
    _descController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Give the knowledge base a name.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final api = context.read<AppState>().api;
      if (api == null) throw Exception('Not connected');
      final created = await api.createKnowledgeBase(
            name,
            _descController.text.trim().isEmpty ? null : _descController.text,
          );
      if (!mounted) return;
      Navigator.of(context).pop(created);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e is StudioApiException ? e.message : 'Create failed: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('New knowledge base', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 14),
          TextField(
            controller: _nameController,
            autofocus: true,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(labelText: 'Name', hintText: 'e.g. Grow notes'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _descController,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            decoration: const InputDecoration(labelText: 'Description (optional)', hintText: 'What is this for?'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            ErrorBox(_error!),
          ],
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _busy ? null : _submit,
              child: _busy
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Create'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Retrieval test: pick a knowledge base (or all), enter a query, and show
/// the scored chunks returned by POST /api/rag/search.
class _TestRetrievalSheet extends StatefulWidget {
  final List<Map<String, dynamic>> bases;
  const _TestRetrievalSheet({required this.bases});

  @override
  State<_TestRetrievalSheet> createState() => _TestRetrievalSheetState();
}

class _TestRetrievalSheetState extends State<_TestRetrievalSheet> {
  final _queryController = TextEditingController();
  String? _selectedKbId;
  bool _searching = false;
  bool _searched = false;
  String? _error;
  List<Map<String, dynamic>> _results = [];

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final q = _queryController.text.trim();
    if (q.isEmpty || _searching) return;
    final api = context.read<AppState>().api;
    if (api == null) return;
    setState(() {
      _searching = true;
      _searched = true;
      _results = [];
      _error = null;
    });
    try {
      final hits = await api.searchKnowledgeBase(q, _selectedKbId);
      if (!mounted) return;
      setState(() {
        _results = hits;
        _searching = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _searching = false;
        _error = e is StudioApiException ? e.message : 'Search failed: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Test retrieval', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(
            'Run a query against the server and inspect the chunks it returns.',
            style: TextStyle(fontSize: 12, color: scheme.onSurface.withValues(alpha: 0.55)),
          ),
          const SizedBox(height: 14),
          DropdownButtonFormField<String?>(
            initialValue: _selectedKbId,
            decoration: const InputDecoration(labelText: 'Knowledge base'),
            items: [
              const DropdownMenuItem<String?>(value: null, child: Text('All knowledge bases')),
              for (final kb in widget.bases)
                DropdownMenuItem<String?>(
                  value: _str(kb, const ['id', 'kb_id', 'kbId']),
                  child: Text(_str(kb, const ['name', 'title'], 'Untitled'), maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (v) => setState(() => _selectedKbId = v),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _queryController,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _run(),
            decoration: const InputDecoration(labelText: 'Query', hintText: 'e.g. what nutrients in week 3?'),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _searching ? null : _run,
              icon: _searching
                  ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.search_rounded, size: 18),
              label: const Text('Run query'),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            ErrorBox(_error!),
          ],
          if (_searching)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_searched && _results.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 16),
              child: EmptyState(icon: Icons.search_off_rounded, title: 'No matches', message: 'Try different words, or another knowledge base.'),
            )
          else if (_searched)
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.4),
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final r in _results)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: StudioCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    _str(r, const ['document_name', 'name', 'title', 'filename', 'file_name'], 'Snippet'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                                  ),
                                ),
                                if (_num(r, const ['score', 'relevance', 'similarity']) != null)
                                  StatusPill(
                                    label: _scoreLabel(_num(r, const ['score', 'relevance', 'similarity'])!),
                                    color: scheme.primary,
                                  ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              _str(r, const ['text', 'content', 'snippet', 'chunk_text', 'chunk', 'body']),
                              style: TextStyle(fontSize: 13, height: 1.4, color: scheme.onSurface.withValues(alpha: 0.8)),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
