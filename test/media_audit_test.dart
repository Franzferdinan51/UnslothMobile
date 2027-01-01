import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:unsloth_studio/core/audio_format.dart';
import 'package:unsloth_studio/core/api_ext_media.dart';

void main() {
  group('audioExtFor', () {
    test('explicit fmt wins', () {
      expect(audioExtFor(fmt: 'flac'), 'flac');
      expect(audioExtFor(fmt: 'WAV'), 'wav');
    });

    test('mime fallback', () {
      expect(audioExtFor(mime: 'audio/mpeg'), 'mp3');
      expect(audioExtFor(mime: 'audio/mp4'), 'm4a');
      expect(audioExtFor(mime: 'audio/ogg; codecs=opus'), 'ogg'); // container wins
      expect(audioExtFor(mime: 'audio/opus'), 'opus');
      expect(audioExtFor(mime: 'audio/x-wav'), 'wav');
    });

    test('magic bytes: RIFF/WAVE, OggS, ftyp, ID3, FLAC', () {
      expect(
        audioExtFor(bytes: Uint8List.fromList([0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x41, 0x56, 0x45])),
        'wav',
      );
      expect(audioExtFor(bytes: Uint8List.fromList([0x4F, 0x67, 0x67, 0x53, 0, 0, 0, 0])), 'ogg');
      expect(
        audioExtFor(bytes: Uint8List.fromList([0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70, 0x6D, 0x70, 0x34, 0x32])),
        'm4a',
      );
      expect(audioExtFor(bytes: Uint8List.fromList([0x49, 0x44, 0x33, 0, 0, 0, 0, 0, 0, 0, 0, 0])), 'mp3');
      expect(audioExtFor(bytes: Uint8List.fromList([0x66, 0x4C, 0x61, 0x43] + List.filled(8, 0))), 'flac');
    });

    test('short byte buffers do not throw and fall back to mp3', () {
      expect(audioExtFor(bytes: Uint8List.fromList([0x52, 0x49])), 'mp3');
      expect(audioExtFor(bytes: Uint8List(0)), 'mp3');
      expect(audioExtFor(), 'mp3');
    });

    test('unknown fmt/mime falls back to mp3', () {
      expect(audioExtFor(fmt: 'xyz'), 'mp3');
      expect(audioExtFor(mime: 'text/plain'), 'mp3');
    });
  });

  group('audioMimeForExt', () {
    test('opus is audio/opus, not audio/ogg', () {
      expect(audioMimeForExt('opus'), 'audio/opus');
      expect(audioMimeForExt('ogg'), 'audio/ogg');
      expect(audioMimeForExt('wav'), 'audio/wav');
      expect(audioMimeForExt('flac'), 'audio/flac');
      expect(audioMimeForExt('m4a'), 'audio/mp4');
      expect(audioMimeForExt('aac'), 'audio/aac');
      expect(audioMimeForExt('mp3'), 'audio/mpeg');
      expect(audioMimeForExt('unknown'), 'audio/mpeg');
    });
  });

  group('libraryKindOf', () {
    test('classifies by contentType prefix', () {
      expect(libraryKindOf({'contentType': 'image/png'}), 'image');
      expect(libraryKindOf({'contentType': 'video/mp4'}), 'video');
      expect(libraryKindOf({'contentType': 'audio/mpeg'}), 'audio');
      expect(libraryKindOf({'contentType': 'application/x-unsloth-model'}), 'model');
    });

    test('falls back to id prefix, then other', () {
      expect(libraryKindOf({'id': 'image:abc'}), 'image');
      expect(libraryKindOf({'id': 'audio:xyz'}), 'audio');
      expect(libraryKindOf({'id': 'weird:1'}), 'other');
      expect(libraryKindOf({}), 'other');
    });
  });
}
