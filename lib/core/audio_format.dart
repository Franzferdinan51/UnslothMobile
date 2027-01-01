import 'dart:typed_data';

/// Works out the real audio container for a downloaded clip.
///
/// Studio serves wav/mp3/ogg/flac/m4a and mostly only says which in the
/// content-type header. iOS's AVPlayer fails on a temp file with no extension
/// ("Failed to set playerItem"), so playback needs a concrete extension.
String audioExtFor({String? fmt, String? mime, Uint8List? bytes}) {
  // 1) magic bytes are the most reliable
  if (bytes != null && bytes.isNotEmpty) {
    String ascii(int o, int n) => String.fromCharCodes(bytes.sublist(o, o + n));
    if (bytes.length >= 12 && ascii(0, 4) == 'RIFF' && ascii(8, 4) == 'WAVE') return 'wav';
    if (bytes.length >= 4 && ascii(0, 4) == 'fLaC') return 'flac';
    if (bytes.length >= 4 && ascii(0, 4) == 'OggS') return 'ogg';
    if (bytes.length >= 8 && ascii(4, 4) == 'ftyp') return 'm4a';
    if (bytes.length >= 3 && ascii(0, 3) == 'ID3') return 'mp3';
    if (bytes.length >= 2 && bytes[0] == 0xFF && (bytes[1] & 0xE0) == 0xE0) return 'mp3';
    if (bytes.length >= 4 && bytes[0] == 0x1A && bytes[1] == 0x45 && bytes[2] == 0xDF && bytes[3] == 0xA3) return 'webm';
  }
  // 2) explicit format name (speech response_format)
  final f = (fmt ?? '').toLowerCase().split('/').last.trim();
  const known = {'mp3', 'wav', 'flac', 'ogg', 'opus', 'm4a', 'aac', 'webm', 'pcm'};
  if (known.contains(f)) return f == 'pcm' ? 'wav' : f;
  // 3) content-type header
  final m = (mime ?? '').toLowerCase().split(';').first.trim();
  switch (m) {
    case 'audio/mpeg':
    case 'audio/mp3':
      return 'mp3';
    case 'audio/wav':
    case 'audio/x-wav':
    case 'audio/wave':
    case 'audio/vnd.wave':
    case 'audio/pcm':
      return 'wav';
    case 'audio/flac':
      return 'flac';
    case 'audio/ogg':
      return 'ogg';
    case 'audio/opus':
      return 'opus';
    case 'audio/mp4':
    case 'audio/m4a':
    case 'audio/x-m4a':
      return 'm4a';
    case 'audio/aac':
      return 'aac';
    case 'audio/webm':
      return 'webm';
  }
  return 'mp3';
}

String audioMimeForExt(String ext) {
  switch (ext) {
    case 'wav':
      return 'audio/wav';
    case 'flac':
      return 'audio/flac';
    case 'ogg':
      return 'audio/ogg';
    case 'opus':
      return 'audio/opus';
    case 'm4a':
      return 'audio/mp4';
    case 'aac':
      return 'audio/aac';
    case 'webm':
      return 'audio/webm';
    default:
      return 'audio/mpeg';
  }
}
