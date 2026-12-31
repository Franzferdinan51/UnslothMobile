import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../widgets/common.dart';
import 'audio_page.dart';
import 'images_page.dart';
import 'translate_page.dart';
import 'video_page.dart';

/// Create hub: Images, Video, Audio and Translate panels in one tab.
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

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
            child: Row(
              children: [
                const StudioMark(size: 40),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'CREATE',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.8,
                          color: scheme.onSurface.withValues(alpha: 0.55),
                        ),
                      ),
                      const Text(
                        'Media studio',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, letterSpacing: -0.4),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            height: 44,
            child: ListView.separated(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: _tabs.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (ctx, i) {
                final t = _tabs[i];
                final sel = i == _index;
                return ChoiceChip(
                  avatar: Icon(t.$1, size: 16, color: sel ? scheme.primary : scheme.onSurface.withValues(alpha: 0.65)),
                  label: Text(t.$2, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                  selected: sel,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _index = i),
                );
              },
            ),
          ),
          const SizedBox(height: 4),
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
