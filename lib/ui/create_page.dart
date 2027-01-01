import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../widgets/common.dart';
import 'audio_page.dart';
import 'create_actions.dart';
import 'create_prompt_sheets.dart';
import 'images_page.dart';
import 'library_page.dart';
import 'translate_page.dart';
import 'video_page.dart';

/// Create hub: Images, Video, Audio and Translate panels in one tab with a
/// unified mode bar, Library shortcut, and shared saved prompts.
class CreatePage extends StatefulWidget {
  const CreatePage({super.key});

  @override
  State<CreatePage> createState() => _CreatePageState();
}

class _CreatePageState extends State<CreatePage> {
  int _index = 0;

  static const _tabs = [
    (Icons.photo_outlined, 'Images'),
    (Icons.movie_creation_outlined, 'Video'),
    (Icons.graphic_eq_rounded, 'Audio'),
    (Icons.translate_rounded, 'Translate'),
  ];

  static const _kinds = ['image', 'video', 'audio', 'translate'];

  @override
  void initState() {
    super.initState();
    CreateActions.instance.mediaIndex.addListener(_onExternalIndex);
  }

  @override
  void dispose() {
    CreateActions.instance.mediaIndex.removeListener(_onExternalIndex);
    super.dispose();
  }

  void _onExternalIndex() {
    final next = CreateActions.instance.mediaIndex.value.clamp(0, _tabs.length - 1);
    if (mounted && next != _index) setState(() => _index = next);
  }

  void _openSavedPrompts() {
    final kind = _kinds[_index];
    showPromptHistorySheet(
      context,
      kind: kind,
      initialSavedOnly: true,
      onPick: (text) => CreateActions.instance.fillPrompt(kind, text),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 6),
            child: Row(
              children: [
                const StudioMark(size: 38),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'CREATE',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.9,
                          color: scheme.onSurface.withValues(alpha: 0.55),
                        ),
                      ),
                      const Text(
                        'Media studio',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.4),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Saved prompts',
                  icon: const Icon(Icons.bookmarks_outlined, size: 21),
                  onPressed: _openSavedPrompts,
                ),
                IconButton(
                  tooltip: 'Library',
                  icon: const Icon(Icons.photo_library_outlined, size: 21),
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const LibraryPage())),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Container(
              height: 44,
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  for (var i = 0; i < _tabs.length; i++)
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(right: i < _tabs.length - 1 ? 3 : 0),
                        child: Material(
                          color: i == _index ? scheme.primary : Colors.transparent,
                          borderRadius: BorderRadius.circular(10),
                          child: InkWell(
                            onTap: () {
                              CreateActions.instance.selectMedia(i);
                              setState(() => _index = i);
                            },
                            borderRadius: BorderRadius.circular(10),
                            child: Center(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      _tabs[i].$1,
                                      size: 15,
                                      color: i == _index ? scheme.onPrimary : scheme.onSurface.withValues(alpha: 0.7),
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      _tabs[i].$2,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: i == _index ? FontWeight.w700 : FontWeight.w600,
                                        color: i == _index ? scheme.onPrimary : scheme.onSurface.withValues(alpha: 0.75),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 2),
          Expanded(
            child: IndexedStack(
              index: _index,
              children: const [
                ImagesPage(),
                VideoPage(),
                AudioPage(),
                TranslatePage(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
