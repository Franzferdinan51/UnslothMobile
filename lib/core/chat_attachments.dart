import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import 'audio_format.dart';
import 'models.dart';

/// What kind of thing the chat composer attaches to a message.
enum AttachmentKind { image, video, audio, text, document }

/// Studio holds attachments inline in the chat request, so keep a message
/// bounded: count, per-file cap and total payload cap.
const int kMaxChatAttachments = 6;
const int kMaxChatAttachmentTotalBytes = 48 * 1024 * 1024;

int maxAttachmentBytes(AttachmentKind k) => switch (k) {
      AttachmentKind.image => 10 * 1024 * 1024,
      AttachmentKind.video => 24 * 1024 * 1024,
      AttachmentKind.audio => 16 * 1024 * 1024,
      AttachmentKind.text => 2 * 1024 * 1024,
      AttachmentKind.document => 16 * 1024 * 1024,
    };

String formatAttachmentSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).round()} KB';
  final mb = bytes / (1024 * 1024);
  return '${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB';
}

String attachmentKindWord(AttachmentKind k) => switch (k) {
      AttachmentKind.image => 'photo',
      AttachmentKind.video => 'video',
      AttachmentKind.audio => 'audio',
      AttachmentKind.text => 'text file',
      AttachmentKind.document => 'file',
    };

const Map<String, String> _mimeByExt = {
  'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'png': 'image/png', 'webp': 'image/webp',
  'gif': 'image/gif', 'heic': 'image/heic', 'heif': 'image/heif', 'bmp': 'image/bmp',
  'mp4': 'video/mp4', 'm4v': 'video/mp4', 'mov': 'video/quicktime', 'webm': 'video/webm',
  'mkv': 'video/x-matroska', '3gp': 'video/3gpp', 'avi': 'video/x-msvideo',
  'mp3': 'audio/mpeg', 'wav': 'audio/wav', 'm4a': 'audio/mp4', 'ogg': 'audio/ogg',
  'oga': 'audio/ogg', 'opus': 'audio/opus', 'flac': 'audio/flac', 'aac': 'audio/aac',
  'pdf': 'application/pdf', 'doc': 'application/msword', 'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'xls': 'application/vnd.ms-excel', 'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'ppt': 'application/vnd.ms-powerpoint', 'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'csv': 'text/csv', 'tsv': 'text/tab-separated-values', 'json': 'application/json',
  'xml': 'application/xml', 'yaml': 'text/yaml', 'yml': 'text/yaml', 'toml': 'text/plain',
  'txt': 'text/plain', 'md': 'text/markdown', 'log': 'text/plain', 'ini': 'text/plain',
  'html': 'text/html', 'htm': 'text/html', 'css': 'text/css', 'js': 'text/javascript',
  'ts': 'text/plain', 'tsx': 'text/plain', 'jsx': 'text/plain', 'dart': 'text/plain',
  'py': 'text/x-python', 'sh': 'text/x-shellscript', 'sql': 'text/plain', 'go': 'text/plain',
  'rs': 'text/plain', 'java': 'text/plain', 'kt': 'text/plain', 'swift': 'text/plain',
  'c': 'text/plain', 'h': 'text/plain', 'cpp': 'text/plain', 'hpp': 'text/plain',
  'cs': 'text/plain', 'rb': 'text/plain', 'php': 'text/plain', 'lua': 'text/plain',
  'zip': 'application/zip', 'epub': 'application/epub+zip',
};

const Set<String> _textExts = {
  'txt', 'md', 'markdown', 'log', 'csv', 'tsv', 'json', 'yaml', 'yml', 'xml', 'toml',
  'ini', 'cfg', 'conf', 'env', 'html', 'htm', 'css', 'js', 'jsx', 'ts', 'tsx', 'dart',
  'py', 'sh', 'bash', 'zsh', 'bat', 'ps1', 'sql', 'go', 'rs', 'java', 'kt', 'swift',
  'c', 'h', 'cpp', 'hpp', 'cs', 'rb', 'php', 'lua', 'r', 'gradle', 'properties', 'tex',
};

String _extOf(String name) {
  final i = name.lastIndexOf('.');
  if (i < 0 || i == name.length - 1) return '';
  return name.substring(i + 1).toLowerCase();
}

/// Content type from the extension (or a caller-declared one when it is useful).
String attachmentMimeFor(String name, {String? declared}) {
  final d = (declared ?? '').trim().toLowerCase().split(';').first;
  if (d.isNotEmpty && d != 'application/octet-stream') return d;
  return _mimeByExt[_extOf(name)] ?? 'application/octet-stream';
}

bool isTextLikeAttachment(String name, String mime) {
  final m = mime.toLowerCase();
  if (m.startsWith('text/')) return true;
  if (m == 'application/json' || m == 'application/xml' || m == 'application/x-yaml') return true;
  return _textExts.contains(_extOf(name));
}

AttachmentKind attachmentKindFor(String name, String mime) {
  final m = mime.toLowerCase();
  if (m.startsWith('image/')) return AttachmentKind.image;
  if (m.startsWith('video/')) return AttachmentKind.video;
  if (m.startsWith('audio/')) return AttachmentKind.audio;
  if (isTextLikeAttachment(name, mime)) return AttachmentKind.text;
  return AttachmentKind.document;
}

/// One file the user attached to the message being composed.
class PendingAttachment {
  final String id;
  final AttachmentKind kind;
  final String name;
  final String mime;
  final Uint8List bytes;
  final String? text; // decoded body for text-like files
  final String? audioFormat;

  const PendingAttachment({
    required this.id,
    required this.kind,
    required this.name,
    required this.mime,
    required this.bytes,
    this.text,
    this.audioFormat,
  });

  int get size => bytes.length;
  String get base64Data => base64Encode(bytes);
  String get dataUrl => 'data:$mime;base64,$base64Data';

  /// The chat content part this attachment becomes.
  ChatPart toPart() => switch (kind) {
        AttachmentKind.image => ChatPart('image_url', dataUrl, name: name, mime: mime, sizeBytes: size),
        AttachmentKind.video => ChatPart('video_url', dataUrl, name: name, mime: mime, sizeBytes: size),
        AttachmentKind.audio => ChatPart('audio', base64Data,
            name: name, mime: mime, format: audioFormat ?? audioExtFor(bytes: bytes, mime: mime), sizeBytes: size),
        AttachmentKind.text => ChatPart('document', text ?? '', name: name, mime: mime, sizeBytes: size),
        AttachmentKind.document => ChatPart('document', dataUrl, name: name, mime: mime, sizeBytes: size),
      };

  /// Studio's chat attachment record (what the web UI stores on a message).
  Map<String, dynamic> toAttachmentRecord() {
    final b64 = base64Encode(bytes);
    final List<Map<String, dynamic>> content = switch (kind) {
      AttachmentKind.image => [
          {'type': 'image', 'image': 'data:$mime;base64,$b64'},
        ],
      AttachmentKind.video => [
          {'type': 'data', 'data': b64, 'mimeType': mime, 'filename': name},
        ],
      AttachmentKind.audio => [
          {'type': 'audio', 'audio': {'data': b64, 'format': audioFormat ?? audioExtFor(bytes: bytes, mime: mime)}},
        ],
      AttachmentKind.text => [
          {'type': 'text', 'text': text ?? ''},
        ],
      AttachmentKind.document => [
          {'type': 'data', 'data': b64, 'mimeType': mime, 'filename': name},
        ],
    };
    return {
      'id': 'att_$id',
      'type': switch (kind) {
        AttachmentKind.image => 'image',
        AttachmentKind.video => 'video',
        AttachmentKind.audio => 'audio',
        AttachmentKind.text => 'text',
        AttachmentKind.document => 'document',
      },
      'name': name,
      'contentType': mime,
      'sizeBytes': size,
      'content': content,
    };
  }
}

class AttachmentPickResult {
  final List<PendingAttachment> added;
  final List<String> skipped;
  const AttachmentPickResult(this.added, this.skipped);
}

int _nextAttachmentSeq = 0;
String _newAttachmentId() {
  _nextAttachmentSeq++;
  return '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}$_nextAttachmentSeq';
}

/// Reads picked files into [PendingAttachment]s, enforcing the caps. Never
/// throws for a single oversized/unsupported file: it lands in `skipped`.
Future<AttachmentPickResult> attachmentsFromPlatformFiles(
  List<PlatformFile> files, {
  int room = kMaxChatAttachments,
  int existingBytes = 0,
}) async {
  final added = <PendingAttachment>[];
  final skipped = <String>[];
  var total = existingBytes;
  for (final f in files) {
    if (added.length >= room) {
      skipped.add('Up to $kMaxChatAttachments attachments per message.');
      break;
    }
    final name = f.name.trim().isEmpty ? 'file' : f.name.trim();
    final mime = attachmentMimeFor(name);
    final kind = attachmentKindFor(name, mime);
    final cap = maxAttachmentBytes(kind);
    int? sizeHint;
    try {
      sizeHint = f.lengthSync() ?? await f.length();
    } catch (_) {}
    if (sizeHint != null && sizeHint > cap) {
      skipped.add('$name is too large (max ${formatAttachmentSize(cap)} for ${attachmentKindWord(kind)}).');
      continue;
    }
    if (sizeHint != null && total + sizeHint > kMaxChatAttachmentTotalBytes) {
      skipped.add('Attachments are over the ${formatAttachmentSize(kMaxChatAttachmentTotalBytes)} per-message limit.');
      continue;
    }
    Uint8List bytes;
    try {
      bytes = await f.readAsBytes();
    } catch (_) {
      skipped.add('Could not read $name.');
      continue;
    }
    if (bytes.length > cap) {
      skipped.add('$name is too large (max ${formatAttachmentSize(cap)} for ${attachmentKindWord(kind)}).');
      continue;
    }
    if (total + bytes.length > kMaxChatAttachmentTotalBytes) {
      skipped.add('Attachments are over the ${formatAttachmentSize(kMaxChatAttachmentTotalBytes)} per-message limit.');
      continue;
    }
    String? text;
    if (kind == AttachmentKind.text) {
      try {
        text = utf8.decode(bytes, allowMalformed: true);
      } catch (_) {
        text = String.fromCharCodes(bytes);
      }
    }
    total += bytes.length;
    added.add(PendingAttachment(
      id: _newAttachmentId(),
      kind: kind,
      name: name,
      mime: mime,
      bytes: bytes,
      text: text,
      audioFormat: kind == AttachmentKind.audio ? audioExtFor(bytes: bytes, mime: mime) : null,
    ));
  }
  return AttachmentPickResult(added, skipped);
}

/// Opens the platform picker for one category ('document' means any file).
Future<AttachmentPickResult> pickChatAttachments(
  AttachmentKind source, {
  int room = kMaxChatAttachments,
  int existingBytes = 0,
}) async {
  final type = switch (source) {
    AttachmentKind.image => FileType.image,
    AttachmentKind.video => FileType.video,
    AttachmentKind.audio => FileType.audio,
    _ => FileType.any,
  };
  List<PlatformFile>? files;
  try {
    files = await FilePicker.pickFiles(type: type);
  } catch (_) {
    files = null;
  }
  if (files == null || files.isEmpty) return const AttachmentPickResult([], []);
  return attachmentsFromPlatformFiles(files, room: room, existingBytes: existingBytes);
}

/// Short label for one media part (used on chips and as a chat title fallback).
String chatPartLabel(ChatPart p) {
  final iconText = switch (p.type) {
    'image_url' => 'Photo',
    'video_url' => 'Video',
    'audio' => 'Audio',
    'document' => (p.mime ?? '').startsWith('text/') ? 'Text file' : (p.mime == 'application/pdf' ? 'PDF' : 'File'),
    _ => 'Attachment',
  };
  final n = (p.name ?? '').trim();
  return n.isEmpty ? iconText : '$iconText · $n';
}

/// One-line summary of a message's media parts, e.g. "Photo" or "3 attachments".
String chatMediaSummary(List<ChatPart> media) {
  if (media.isEmpty) return '';
  if (media.length == 1) return chatPartLabel(media.first);
  final imgs = media.where((p) => p.type == 'image_url').length;
  if (imgs == media.length) return '$imgs photos';
  return '${media.length} attachments';
}

/// Attachment record safe for the local prefs archive: metadata and the
/// original-file pointer, without the inline base64 payload.
Map<String, dynamic> localAttachmentRecord(Map<String, dynamic> a) => {
      for (final e in a.entries)
        if (e.key != 'content') e.key: e.value,
    };
