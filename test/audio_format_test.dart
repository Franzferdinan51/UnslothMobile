import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:unsloth_studio/core/audio_format.dart';

void main() {
  test('audio container resolution prefers magic bytes', () {
    final wav = Uint8List.fromList('RIFF0000WAVEfmt '.codeUnits);
    expect(audioExtFor(bytes: wav), 'wav');
    // content-type says wav (what Studio serves for ACE-Step clips)
    expect(audioExtFor(mime: 'audio/wav'), 'wav');
    expect(audioExtFor(fmt: 'mp3', mime: 'audio/wav', bytes: wav), 'wav');
  });

  test('falls back to format name then content-type then mp3', () {
    expect(audioExtFor(fmt: 'flac'), 'flac');
    expect(audioExtFor(fmt: 'pcm'), 'wav');
    expect(audioExtFor(mime: 'audio/mpeg; charset=binary'), 'mp3');
    expect(audioExtFor(mime: 'audio/ogg'), 'ogg');
    expect(audioExtFor(mime: 'audio/mp4'), 'm4a');
    expect(audioExtFor(), 'mp3');
  });

  test('mime mapping covers every extension we hand to iOS', () {
    for (final ext in ['wav', 'mp3', 'flac', 'ogg', 'opus', 'm4a', 'aac', 'webm']) {
      expect(audioMimeForExt(ext), startsWith('audio/'));
    }
  });
}
