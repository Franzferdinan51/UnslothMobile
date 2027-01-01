import 'dart:convert';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../core/audio_format.dart';
import '../core/chat_attachments.dart';
import '../core/models.dart';
import '../theme/app_theme.dart';

/// Decoded bytes of a media part, or null when only a placeholder is stored.
Uint8List? attachmentBytes(ChatPart p) {
  if (p.text.isEmpty) return null;
  if (p.type == 'audio') {
    if (p.text.startsWith('data:')) {
      final i = p.text.indexOf(',');
      if (i < 0) return null;
      try {
        return base64Decode(p.text.substring(i + 1));
      } catch (_) {
        return base64Decode(p.text);
      }
    }
    try {
      return base64Decode(p.text);
    } catch (_) {
      return null;
    }
  }
  if (p.type == 'document' && !p.text.startsWith('data:')) {
    return Uint8List.fromList(utf8.encode(p.text));
  }
  if (p.text.startsWith('data:')) {
    final i = p.text.indexOf(',');
    if (i < 0) return null;
    try {
      return base64Decode(p.text.substring(i + 1));
    } catch (_) {
      return null;
    }
  }
  return null;
}

String _partSize(ChatPart p, Uint8List? bytes) {
  final n = p.sizeBytes ?? bytes?.length ?? 0;
  return n > 0 ? formatAttachmentSize(n) : '';
}

IconData _iconForPart(ChatPart p) => switch (p.type) {
      'image_url' => Icons.photo_outlined,
      'video_url' => Icons.movie_outlined,
      'audio' => Icons.graphic_eq_rounded,
      'document' => (p.mime ?? '') == 'application/pdf' ? Icons.picture_as_pdf_outlined : Icons.description_outlined,
      _ => Icons.insert_drive_file_outlined,
    };

/// Media (photos, video, audio, documents) inside a chat bubble.
class ChatMediaView extends StatelessWidget {
  final List<ChatPart> parts;
  final bool compact;
  const ChatMediaView({super.key, required this.parts, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final media = parts.where((p) => p.isMedia).toList();
    if (media.isEmpty) return const SizedBox.shrink();
    final thumbs = media.where((p) => p.type == 'image_url').toList();
    final others = media.where((p) => p.type != 'image_url').toList();
    const gap = SizedBox(height: 6);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (thumbs.isNotEmpty)
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [for (final t in thumbs) _ImageThumb(part: t, compact: compact)],
          ),
        if (thumbs.isNotEmpty && others.isNotEmpty) gap,
        for (var i = 0; i < others.length; i++) ...[
          if (i > 0) gap,
          others[i].type == 'audio'
              ? _AudioTile(part: others[i])
              : _FileTile(part: others[i]),
        ],
      ],
    );
  }
}

class _ImageThumb extends StatelessWidget {
  final ChatPart part;
  final bool compact;
  const _ImageThumb({required this.part, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final bytes = attachmentBytes(part);
    final maxSide = compact ? 120.0 : 168.0;
    if (bytes == null) {
      return _PlaceholderChip(icon: Icons.photo_outlined, label: chatPartLabel(part));
    }
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => openAttachmentViewer(context, part),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxSide, maxHeight: maxSide),
          child: Image.memory(
            bytes,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => Container(
              width: 120,
              height: 90,
              color: scheme.onSurface.withValues(alpha: 0.08),
              alignment: Alignment.center,
              child: Icon(Icons.broken_image_outlined, color: scheme.onSurface.withValues(alpha: 0.6)),
            ),
          ),
        ),
      ),
    );
  }
}

class _PlaceholderChip extends StatelessWidget {
  final IconData icon;
  final String label;
  const _PlaceholderChip({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: scheme.onSurface.withValues(alpha: 0.7)),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: scheme.onSurface.withValues(alpha: 0.8)),
            ),
          ),
        ],
      ),
    );
  }
}

class _FileTile extends StatelessWidget {
  final ChatPart part;
  const _FileTile({required this.part});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final bytes = attachmentBytes(part);
    final label = chatPartLabel(part);
    final size = _partSize(part, bytes);
    final isVideo = part.type == 'video_url';
    final playable = isVideo ? bytes != null : true;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: playable
          ? () {
              if (isVideo) {
                openVideoViewer(context, part);
              } else {
                openDocumentViewer(context, part);
              }
            }
          : null,
      child: Container(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.68),
        padding: const EdgeInsets.fromLTRB(10, 8, 12, 8),
        decoration: BoxDecoration(
          color: scheme.onSurface.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: scheme.onSurface.withValues(alpha: 0.08)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(_iconForPart(part), size: 18, color: scheme.primary),
                ),
                if (isVideo && bytes != null)
                  Positioned(
                    right: -2,
                    bottom: -2,
                    child: Icon(Icons.play_circle_fill_rounded, size: 16, color: scheme.primary),
                  ),
              ],
            ),
            const SizedBox(width: 9),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                  if (size.isNotEmpty)
                    Text(
                      size,
                      style: TextStyle(fontSize: 11, color: scheme.onSurface.withValues(alpha: 0.55)),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AudioTile extends StatefulWidget {
  final ChatPart part;
  const _AudioTile({required this.part});

  @override
  State<_AudioTile> createState() => _AudioTileState();
}

class _AudioTileState extends State<_AudioTile> {
  final _player = AudioPlayer();
  bool _playing = false;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _player.onPlayerComplete.listen((_) {
      if (mounted) setState(() => _playing = false);
    });
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    if (_loading) return;
    if (_playing) {
      await _player.pause();
      if (mounted) setState(() => _playing = false);
      return;
    }
    if (_error != null) {
      // Try again from the start after a failure.
      setState(() => _error = null);
    }
    final bytes = attachmentBytes(widget.part);
    if (bytes == null) return;
    setState(() => _loading = true);
    try {
      final ext = audioExtFor(fmt: widget.part.format, mime: widget.part.mime, bytes: bytes);
      final type = audioMimeForExt(ext);
      if (!kIsWeb && (defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.macOS)) {
        final dir = Directory('${Directory.systemTemp.path}/unsloth_chat_audio');
        if (!await dir.exists()) await dir.create(recursive: true);
        final file = File('${dir.path}/clip_${DateTime.now().microsecondsSinceEpoch}.$ext');
        await file.writeAsBytes(bytes, flush: true);
        await _player.play(DeviceFileSource(file.path, mimeType: type));
      } else {
        await _player.play(BytesSource(bytes, mimeType: type));
      }
      if (!mounted) return;
      setState(() {
        _loading = false;
        _playing = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _playing = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final part = widget.part;
    final bytes = attachmentBytes(part);
    final size = _partSize(part, bytes);
    final label = chatPartLabel(part);
    final minutes = part.format ?? '';
    return Container(
      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.68),
      padding: const EdgeInsets.fromLTRB(6, 6, 12, 6),
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: scheme.onSurface.withValues(alpha: 0.08)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: _playing ? 'Pause' : 'Play',
            onPressed: bytes == null ? null : _toggle,
            icon: _loading
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : Icon(
                    _playing ? Icons.pause_circle_filled_rounded : Icons.play_circle_fill_rounded,
                    size: 28,
                    color: bytes == null ? scheme.onSurface.withValues(alpha: 0.3) : scheme.primary,
                  ),
          ),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
                Text(
                  _error != null
                      ? 'Could not play'
                      : [if (minutes.isNotEmpty) minutes.toUpperCase(), if (size.isNotEmpty) size].join(' · ') ,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: scheme.onSurface.withValues(alpha: 0.55)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Full-screen image viewer with pinch zoom.
Future<void> openAttachmentViewer(BuildContext context, ChatPart part) async {
  final bytes = attachmentBytes(part);
  if (bytes == null) return;
  await showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.92),
    builder: (ctx) => Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: Stack(
        children: [
          Center(
            child: InteractiveViewer(
              minScale: 1,
              maxScale: 5,
              child: Image.memory(bytes, fit: BoxFit.contain),
            ),
          ),
          Positioned(
            top: 12,
            right: 12,
            child: SafeArea(
              child: IconButton.filledTonal(
                tooltip: 'Close',
                onPressed: () => Navigator.pop(ctx),
                icon: const Icon(Icons.close_rounded),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Plays a video part from its inline bytes in a sheet.
Future<void> openVideoViewer(BuildContext context, ChatPart part) async {
  final bytes = attachmentBytes(part);
  if (bytes == null) return;
  final mime = (part.mime ?? 'video/mp4').toLowerCase();
  final ext = mime.contains('webm')
      ? 'webm'
      : mime.contains('quicktime') || mime.contains('mov')
          ? 'mov'
          : mime.contains('matroska')
              ? 'mkv'
              : 'mp4';
  final dir = Directory('${Directory.systemTemp.path}/unsloth_chat_video');
  if (!await dir.exists()) await dir.create(recursive: true);
  final file = File('${dir.path}/clip_${DateTime.now().microsecondsSinceEpoch}.$ext');
  await file.writeAsBytes(bytes, flush: true);
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (ctx) => Dialog(
      insetPadding: const EdgeInsets.all(12),
      clipBehavior: Clip.antiAlias,
      child: _VideoViewer(file: file, title: part.name ?? 'Video'),
    ),
  );
  try {
    await file.delete();
  } catch (_) {}
}

class _VideoViewer extends StatefulWidget {
  final File file;
  final String title;
  const _VideoViewer({required this.file, required this.title});

  @override
  State<_VideoViewer> createState() => _VideoViewerState();
}

class _VideoViewerState extends State<_VideoViewer> {
  late final VideoPlayerController _controller;
  bool _ready = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.file(widget.file);
    _controller.addListener(_onTick);
    _init();
  }

  void _onTick() {
    if (mounted) setState(() {});
  }

  Future<void> _init() async {
    try {
      await _controller.initialize();
      await _controller.setLooping(false);
      if (!mounted) return;
      setState(() => _ready = true);
      await _controller.play();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onTick);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final v = _controller.value;
    final playing = v.isPlaying;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 6, 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                tooltip: 'Close',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.all(20),
            child: Text('Could not play this video.\n$_error', style: TextStyle(color: scheme.error, fontSize: 12.5)),
          )
        else if (!_ready)
          const SizedBox(height: 200, child: Center(child: CircularProgressIndicator()))
        else
          AspectRatio(
            aspectRatio: v.aspectRatio > 0 ? v.aspectRatio : 16 / 9,
            child: Stack(
              alignment: Alignment.center,
              children: [
                VideoPlayer(_controller),
                if (!playing)
                  IconButton.filled(
                    iconSize: 40,
                    onPressed: () => _controller.play(),
                    icon: const Icon(Icons.play_arrow_rounded),
                  ),
              ],
            ),
          ),
        if (_ready && _error == null)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
            child: Row(
              children: [
                IconButton(
                  onPressed: () => playing ? _controller.pause() : _controller.play(),
                  icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                ),
                Expanded(
                  child: VideoProgressIndicator(
                    _controller,
                    allowScrubbing: true,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Sheet showing a text document's content (or basic file info for binaries).
Future<void> openDocumentViewer(BuildContext context, ChatPart part) async {
  final scheme = context.colors;
  final bytes = attachmentBytes(part);
  final mime = part.mime ?? '';
  final isText = mime.startsWith('text/') || mime == 'application/json' || part.type == 'document' && !part.text.startsWith('data:');
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.8),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(_iconForPart(part), size: 20, color: scheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      part.name?.isNotEmpty == true ? part.name! : chatPartLabel(part),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                    ),
                  ),
                  Text(
                    [if (mime.isNotEmpty) mime, if (_partSize(part, bytes).isNotEmpty) _partSize(part, bytes)].join(' · '),
                    style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.55)),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (isText && bytes != null)
                Flexible(
                  child: SingleChildScrollView(
                    child: SelectableText(
                      utf8.decode(bytes, allowMalformed: true),
                      style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5, height: 1.45),
                    ),
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    bytes == null
                        ? 'This file is not stored on this device. It is available in the conversation on the Studio server.'
                        : 'Attached to this message — the model received the file with the prompt.',
                    style: TextStyle(fontSize: 12.5, color: scheme.onSurface.withValues(alpha: 0.7)),
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Composer strip showing files waiting to be sent, each removable.
class PendingAttachmentStrip extends StatelessWidget {
  final List<PendingAttachment> attachments;
  final ValueChanged<String> onRemove;
  final bool enabled;
  const PendingAttachmentStrip({super.key, required this.attachments, required this.onRemove, this.enabled = true});

  @override
  Widget build(BuildContext context) {
    if (attachments.isEmpty) return const SizedBox.shrink();
    final scheme = context.colors;
    return SizedBox(
      height: 62,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(2, 6, 2, 4),
        itemCount: attachments.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (context, i) {
          final a = attachments[i];
          return Container(
            constraints: const BoxConstraints(maxWidth: 190),
            padding: const EdgeInsets.fromLTRB(6, 5, 2, 5),
            decoration: BoxDecoration(
              color: scheme.onSurface.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: scheme.onSurface.withValues(alpha: 0.10)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: 38,
                    height: 38,
                    child: a.kind == AttachmentKind.image
                        ? Image.memory(a.bytes, fit: BoxFit.cover, gaplessPlayback: true)
                        : Container(
                            color: scheme.primary.withValues(alpha: 0.14),
                            alignment: Alignment.center,
                            child: Icon(
                              switch (a.kind) {
                                AttachmentKind.video => Icons.movie_outlined,
                                AttachmentKind.audio => Icons.graphic_eq_rounded,
                                AttachmentKind.text => Icons.notes_rounded,
                                AttachmentKind.document => a.mime == 'application/pdf' ? Icons.picture_as_pdf_outlined : Icons.description_outlined,
                                _ => Icons.insert_drive_file_outlined,
                              },
                              size: 19,
                              color: scheme.primary,
                            ),
                          ),
                  ),
                ),
                const SizedBox(width: 7),
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        a.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                      Text(
                        formatAttachmentSize(a.size),
                        style: TextStyle(fontSize: 10.5, color: scheme.onSurface.withValues(alpha: 0.55)),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                  tooltip: 'Remove ${a.name}',
                  onPressed: enabled ? () => onRemove(a.id) : null,
                  icon: Icon(Icons.close_rounded, size: 17, color: scheme.onSurface.withValues(alpha: 0.65)),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
