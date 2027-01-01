import 'package:flutter/foundation.dart';

/// Media indices inside Create's `IndexedStack`.
abstract final class CreateMediaIndex {
  static const images = 0;
  static const video = 1;
  static const audio = 2;
  static const translate = 3;
}

class ImageToolHandoff {
  final int nonce;
  final String toolId; // generate, transform, edit, inpaint, extend, upscale, reference
  final Map<String, dynamic>? sourceImage;

  const ImageToolHandoff(this.nonce, this.toolId, this.sourceImage);
}

class VideoToolHandoff {
  final int nonce;
  final String videoTab; // create, animate, reference, continue, restyle
  final Map<String, dynamic>? firstFrame;
  final Map<String, dynamic>? clip;

  const VideoToolHandoff(this.nonce, this.videoTab, {this.firstFrame, this.clip});
}

class PromptFillHandoff {
  final int nonce;
  final String kind; // image, video, audio, translate
  final String text;

  const PromptFillHandoff(this.nonce, this.kind, this.text);
}

/// In-session coordinator for cross-tool Create workflows ("Send to Animate",
/// "Remix in Edit", picking a saved prompt from the Create app bar). In-memory
/// only — never sends prompts anywhere or touches server state.
class CreateActions {
  CreateActions._();
  static final CreateActions instance = CreateActions._();

  final ValueNotifier<int> mediaIndex = ValueNotifier<int>(CreateMediaIndex.images);
  final ValueNotifier<ImageToolHandoff?> imageHandoff = ValueNotifier<ImageToolHandoff?>(null);
  final ValueNotifier<VideoToolHandoff?> videoHandoff = ValueNotifier<VideoToolHandoff?>(null);
  final ValueNotifier<PromptFillHandoff?> promptFill = ValueNotifier<PromptFillHandoff?>(null);
  int _nonce = 0;

  void selectMedia(int index) {
    mediaIndex.value = index;
  }

  void sendImageToTool(Map<String, dynamic> item, String toolId) {
    imageHandoff.value = ImageToolHandoff(++_nonce, toolId, Map<String, dynamic>.from(item));
    mediaIndex.value = CreateMediaIndex.images;
  }

  void sendImageToVideo(Map<String, dynamic> item, {String videoTab = 'animate'}) {
    videoHandoff.value = VideoToolHandoff(++_nonce, videoTab, firstFrame: Map<String, dynamic>.from(item));
    mediaIndex.value = CreateMediaIndex.video;
  }

  void sendClipToContinue(Map<String, dynamic> clip) {
    videoHandoff.value = VideoToolHandoff(++_nonce, 'continue', clip: Map<String, dynamic>.from(clip));
    mediaIndex.value = CreateMediaIndex.video;
  }

  void fillPrompt(String kind, String text) {
    promptFill.value = PromptFillHandoff(++_nonce, kind, text);
    switch (kind) {
      case 'video':
        mediaIndex.value = CreateMediaIndex.video;
        break;
      case 'audio':
        mediaIndex.value = CreateMediaIndex.audio;
        break;
      case 'translate':
        mediaIndex.value = CreateMediaIndex.translate;
        break;
      default:
        mediaIndex.value = CreateMediaIndex.images;
    }
  }
}
