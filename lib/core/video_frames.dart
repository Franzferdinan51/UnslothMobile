
import 'dart:io';

import 'package:flutter/services.dart';

/// Still frames sampled from a video, plus the clip's duration.
class VideoFrames {
  final List<Uint8List> frames;
  final Duration duration;
  const VideoFrames(this.frames, this.duration);
}

typedef VideoFrameExtractor = Future<VideoFrames?> Function(Uint8List bytes, {String? mime, String? name});

/// Overridable in tests, where the platform channel is not available.
VideoFrameExtractor videoFrameExtractor = extractVideoFrames;

const int kMaxVideoFrames = 6;
const int kVideoFrameMaxHeight = 512;

const MethodChannel _channel = MethodChannel('com.duckets.unsloth/video_frames');

String _extFor(String? name, String? mime) {
  final n = (name ?? '').toLowerCase();
  final i = n.lastIndexOf('.');
  if (i > 0 && i < n.length - 1 && n.length - i <= 6) return n.substring(i + 1);
  final m = (mime ?? '').toLowerCase();
  if (m.contains('quicktime')) return 'mov';
  if (m.contains('webm')) return 'webm';
  if (m.contains('matroska')) return 'mkv';
  if (m.contains('3gpp')) return '3gp';
  return 'mp4';
}

/// Samples up to [kMaxVideoFrames] JPEG stills evenly across [bytes].
///
/// OpenAI-compatible backends (LM Studio and the like, reached through
/// Studio's external provider) only accept `text` and `image_url` content
/// parts, so a clip has to travel as pictures rather than a `video_url` part.
/// Returns null when the clip cannot be decoded on this device.
///
/// The actual decoding is native (Android MediaMetadataRetriever / iOS
/// AVAssetImageGenerator) over the `com.duckets.unsloth/video_frames` channel —
/// it returns {durationMs, frames: [Uint8List]}. Writing the clip to a temp
/// file first keeps the native side simple.
Future<VideoFrames?> extractVideoFrames(Uint8List bytes, {String? mime, String? name}) async {
  if (bytes.isEmpty) return null;
  Directory? dir;
  try {
    dir = await Directory.systemTemp.createTemp('us_video_');
    final file = File('${dir.path}/clip.${_extFor(name, mime)}');
    await file.writeAsBytes(bytes, flush: true);
    final res = await _channel.invokeMapMethod<String, dynamic>('extractFrames', {
      'path': file.path,
      'count': kMaxVideoFrames,
      'maxHeight': kVideoFrameMaxHeight,
    });
    if (res == null) return null;
    final raw = res['frames'];
    final frames = <Uint8List>[];
    if (raw is List) {
      for (final f in raw) {
        if (f is Uint8List && f.isNotEmpty) {
          frames.add(f);
        } else if (f is List) {
          final b = Uint8List.fromList(f.map((e) => (e as num).toInt()).toList());
          if (b.isNotEmpty) frames.add(b);
        }
      }
    }
    if (frames.isEmpty) return null;
    final ms = (res['durationMs'] as num?)?.toInt() ?? 0;
    return VideoFrames(frames, Duration(milliseconds: ms));
  } catch (_) {
    return null;
  } finally {
    try {
      await dir?.delete(recursive: true);
    } catch (_) {}
  }
}
