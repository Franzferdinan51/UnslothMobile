import 'package:flutter/material.dart';

import '../core/create_prompt_library.dart';
import '../services/create_prompt_store.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';

/// Modality-specific starter prompts for non-image Create tools.
const List<String> kVideoPromptStarters = [
  'Slow cinematic dolly-in through a misty pine forest at dawn, volumetric sunbeams filtering through tall trees.',
  'A tiny robot barista carefully pouring latte art in a sunlit Tokyo cafe, shallow depth of field, warm tones.',
  'Aerial drone shot gliding over turquoise glacier water toward snow-capped mountain peaks, crisp morning light.',
  'Macro shot of a paper flower unfolding in time-lapse, petals opening one by one, soft studio lighting.',
  'Neon-lit rainy street at night reflecting pink and cyan signs, a figure with a transparent umbrella walks toward camera.',
];

const List<String> kAudioPromptStarters = [
  'Welcome back to the show. Today we are unpacking how a tiny idea turns into something you use every single day.',
  'A calm, warm narrator voice for a bedtime story about a lighthouse keeper and the sea.',
  'Energetic product trailer voiceover: crisp articulation, upbeat momentum, confident finish.',
  'A gentle reminder whispered close to the microphone: take a breath, slow down, you have got plenty of time.',
];

const List<String> kTranslatePromptStarters = [
  'Where is the nearest train station, and how late do the trains run tonight?',
  'Could we have a table for two by the window, please?',
  'Thank you so much for your help — this was exactly what I needed.',
  'The package arrived safely, but can you confirm the delivery time for tomorrow?',
];

class PromptAssistStrip extends StatelessWidget {
  final TextEditingController controller;
  final String kind; // image, video, audio, translate
  final VoidCallback onChanged;
  final void Function(CreatePromptIdea idea)? onIdeaApplied;

  const PromptAssistStrip({
    super.key,
    required this.controller,
    required this.kind,
    required this.onChanged,
    this.onIdeaApplied,
  });

  bool get _isVisual => kind == 'image' || kind == 'video';

  void _toggleTag(CreateStyleTag tag) {
    final next = applyStyleTagToPrompt(controller.text, tag, !promptHasStyleTag(controller.text, tag));
    controller.text = next;
    controller.selection = TextSelection.collapsed(offset: next.length);
    onChanged();
  }

  Future<void> _saveCurrent(BuildContext context) async {
    final text = controller.text.trim();
    if (text.isEmpty) {
      toast(context, 'Write a prompt first, then bookmark it');
      return;
    }
    await CreatePromptStore().savePrompt(title: '', text: text, kind: kind);
    if (context.mounted) toast(context, 'Bookmarked to Saved prompts');
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final quickTags = kCreateStyleTags.take(6).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            _AssistButton(
              icon: Icons.lightbulb_outline_rounded,
              label: 'Ideas',
              onTap: () => showIdeaLibrarySheet(
                context,
                kind: kind,
                onIdea: (idea) {
                  controller.text = idea.prompt;
                  controller.selection = TextSelection.collapsed(offset: idea.prompt.length);
                  onIdeaApplied?.call(idea);
                  onChanged();
                },
                onStarter: (text) {
                  controller.text = text;
                  controller.selection = TextSelection.collapsed(offset: text.length);
                  onChanged();
                },
              ),
            ),
            if (_isVisual)
              _AssistButton(
                icon: Icons.auto_fix_high_rounded,
                label: 'Styles',
                onTap: () => showStyleTagsSheet(
                  context,
                  controller: controller,
                  onChanged: onChanged,
                ),
              ),
            _AssistButton(
              icon: controller.text.trim().isEmpty ? Icons.bookmark_border_rounded : Icons.bookmark_add_outlined,
              label: 'Save',
              onTap: () => _saveCurrent(context),
            ),
            _AssistButton(
              icon: Icons.history_rounded,
              label: 'History',
              onTap: () => showPromptHistorySheet(
                context,
                kind: kind,
                onPick: (text) {
                  controller.text = text;
                  controller.selection = TextSelection.collapsed(offset: text.length);
                  onChanged();
                },
              ),
            ),
          ],
        ),
        if (_isVisual) ...[
          const SizedBox(height: 8),
          SizedBox(
            height: 32,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final t in quickTags)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(t.label, style: const TextStyle(fontSize: 11.5)),
                      selected: promptHasStyleTag(controller.text, t),
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      onSelected: (_) => _toggleTag(t),
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (controller.text.isNotEmpty)
          Align(
            alignment: Alignment.centerRight,
            child: Text(
              '${controller.text.length} chars',
              style: TextStyle(fontSize: 10.5, color: scheme.onSurface.withValues(alpha: 0.42)),
            ),
          ),
      ],
    );
  }
}

class _AssistButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _AssistButton({required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    return ActionChip(
      avatar: Icon(icon, size: 15, color: scheme.primary),
      label: Text(label, style: const TextStyle(fontSize: 12)),
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      onPressed: onTap,
    );
  }
}

Future<void> showPromptHistorySheet(
  BuildContext context, {
  required String kind,
  required void Function(String text) onPick,
  bool initialSavedOnly = false,
}) async {
  final store = CreatePromptStore();
  var showSaved = true;
  await showStudioSheet<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) {
        return SizedBox(
          height: MediaQuery.sizeOf(ctx).height * 0.76,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 6, 18, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        showSaved ? 'Saved prompts' : 'Prompt history',
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                      ),
                    ),
                    if (showSaved)
                      SegmentedButton<bool>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(value: true, label: Text('Saved'), icon: Icon(Icons.bookmark_outline_rounded, size: 14)),
                          ButtonSegment(value: false, label: Text('Recent'), icon: Icon(Icons.history_rounded, size: 14)),
                        ],
                        selected: {showSaved},
                        onSelectionChanged: (s) => setLocal(() => showSaved = s.first),
                      )
                    else
                      TextButton.icon(
                        onPressed: () => setLocal(() => showSaved = true),
                        icon: const Icon(Icons.bookmark_outline_rounded, size: 16),
                        label: const Text('Saved'),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: FutureBuilder(
                  future: showSaved ? store.loadSavedPrompts(kind) : store.loadHistory(kind),
                  builder: (ctx, snap) {
                    if (showSaved) {
                      final items = (snap.data as List<SavedPromptItem>?) ?? const <SavedPromptItem>[];
                      if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                      if (items.isEmpty) {
                        return const EmptyState(
                          icon: Icons.bookmark_border_rounded,
                          title: 'No saved prompts yet',
                          message: 'Tap Save under any prompt box to bookmark it for one-tap reuse.',
                        );
                      }
                      return ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                        itemCount: items.length,
                        itemBuilder: (ctx, i) {
                          final item = items[i];
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: StudioCard(
                              onTap: () {
                                Navigator.pop(ctx);
                                onPick(item.text);
                              },
                              padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(item.title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                                        const SizedBox(height: 4),
                                        Text(
                                          item.text,
                                          maxLines: 3,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(fontSize: 12.5, color: context.colors.onSurface.withValues(alpha: 0.7)),
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Delete saved prompt',
                                    icon: const Icon(Icons.delete_outline_rounded, size: 20),
                                    onPressed: () async {
                                      await store.deleteSavedPrompt(item.id);
                                      setLocal(() {});
                                    },
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      );
                    }
                    final items = (snap.data as List<String>?) ?? const <String>[];
                    if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                    if (items.isEmpty) {
                      return const EmptyState(
                        icon: Icons.history_rounded,
                        title: 'No recent prompts',
                        message: 'Prompts you generate are kept locally on this device for quick reuse.',
                      );
                    }
                    return ListView(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                      children: [
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            icon: const Icon(Icons.clear_all_rounded, size: 18),
                            label: const Text('Clear history'),
                            onPressed: () async {
                              await store.clearHistory(kind);
                              setLocal(() {});
                            },
                          ),
                        ),
                        for (final text in items)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: StudioCard(
                              onTap: () {
                                Navigator.pop(ctx);
                                onPick(text);
                              },
                              padding: const EdgeInsets.all(12),
                              child: Text(text, maxLines: 4, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

Future<void> showStyleTagsSheet(
  BuildContext context, {
  required TextEditingController controller,
  required VoidCallback onChanged,
}) async {
  var category = 'All';
  await showStudioSheet<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) {
        final categories = ['All', ...createStyleCategories()];
        final tags = kCreateStyleTags.where((t) => category == 'All' || t.category == category).toList();
        return SizedBox(
          height: MediaQuery.sizeOf(ctx).height * 0.74,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(18, 6, 18, 8),
                child: Text('Style & atmosphere tags', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              ),
              SizedBox(
                height: 36,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  children: [
                    for (final c in categories)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(c, style: const TextStyle(fontSize: 12)),
                          selected: category == c,
                          showCheckmark: false,
                          onSelected: (_) => setLocal(() => category = c),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 24),
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final t in tags)
                          FilterChip(
                            label: Text(t.label),
                            selected: promptHasStyleTag(controller.text, t),
                            onSelected: (sel) {
                              final next = applyStyleTagToPrompt(controller.text, t, sel);
                              controller.text = next;
                              controller.selection = TextSelection.collapsed(offset: next.length);
                              onChanged();
                              setLocal(() {});
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Tags edit your prompt text directly — nothing hidden is sent.',
                      style: TextStyle(fontSize: 11.5, color: context.colors.onSurface.withValues(alpha: 0.55)),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                child: FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Done')),
              ),
            ],
          ),
        );
      },
    ),
  );
}

Future<void> showIdeaLibrarySheet(
  BuildContext context, {
  required String kind,
  required void Function(CreatePromptIdea idea) onIdea,
  required void Function(String text) onStarter,
}) async {
  final store = CreatePromptStore();
  var query = '';
  var category = 'All';
  var starredOnly = false;
  final searchCtrl = TextEditingController();

  final isImage = kind == 'image';
  final starters = switch (kind) {
    'video' => kVideoPromptStarters,
    'audio' => kAudioPromptStarters,
    'translate' => kTranslatePromptStarters,
    _ => const <String>[],
  };

  await showStudioSheet<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) {
        Future<void> starIdea(String id) async {
          await store.toggleStarredIdea(id);
          setLocal(() {});
        }

        return SizedBox(
          height: MediaQuery.sizeOf(ctx).height * 0.8,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 6, 12, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(isImage ? 'Prompt ideas' : 'Starter prompts',
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                    ),
                    if (isImage)
                      IconButton(
                        tooltip: 'Surprise me',
                        icon: const Icon(Icons.casino_rounded, color: StudioColors.info),
                        onPressed: () async {
                          final starred = await store.loadStarredIdeaIds();
                          final pool = starredOnly
                              ? filterCreatePromptIdeas(query: query, category: category).where((e) => starred.contains(e.id)).toList()
                              : filterCreatePromptIdeas(query: query, category: category);
                          final idea = pool.isNotEmpty ? (pool.toList()..shuffle()).first : randomCreatePromptIdea();
                          if (ctx.mounted) Navigator.pop(ctx);
                          onIdea(idea);
                        },
                      ),
                  ],
                ),
              ),
              if (isImage) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TextField(
                    controller: searchCtrl,
                    onChanged: (v) => setLocal(() => query = v),
                    decoration: const InputDecoration(
                      hintText: 'Search styles, subjects…',
                      prefixIcon: Icon(Icons.search_rounded, size: 19),
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                FutureBuilder<Set<String>>(
                  future: store.loadStarredIdeaIds(),
                  builder: (ctx, starSnap) {
                    final starred = starSnap.data ?? const <String>{};
                    final cats = ['All', '★ Starred', ...createPromptIdeaCategories()];
                    final ideas = filterCreatePromptIdeas(query: query, category: starredOnly ? 'All' : category)
                        .where((e) => !starredOnly || starred.contains(e.id))
                        .toList();
                    return Expanded(
                      child: Column(
                        children: [
                          SizedBox(
                            height: 34,
                            child: ListView(
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              children: [
                                for (final c in cats)
                                  Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: ChoiceChip(
                                      label: Text(c, style: const TextStyle(fontSize: 11.5)),
                                      selected: c == '★ Starred' ? starredOnly : (!starredOnly && category == c),
                                      showCheckmark: false,
                                      onSelected: (_) => setLocal(() {
                                        if (c == '★ Starred') {
                                          starredOnly = true;
                                        } else {
                                          starredOnly = false;
                                          category = c;
                                        }
                                      }),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: ideas.isEmpty
                                ? const EmptyState(
                                    icon: Icons.lightbulb_outline_rounded,
                                    title: 'No matching ideas',
                                    message: 'Try another category or clear the search.',
                                  )
                                : ListView.builder(
                                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
                                    itemCount: ideas.length,
                                    itemBuilder: (ctx, i) {
                                      final idea = ideas[i];
                                      final isStarred = starred.contains(idea.id);
                                      return Padding(
                                        padding: const EdgeInsets.only(bottom: 8),
                                        child: StudioCard(
                                          onTap: () {
                                            Navigator.pop(ctx);
                                            onIdea(idea);
                                          },
                                          padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Row(
                                                children: [
                                                  Text(idea.tag, style: const TextStyle(fontSize: 18)),
                                                  const SizedBox(width: 8),
                                                  Expanded(
                                                    child: Text(idea.title,
                                                        maxLines: 1,
                                                        overflow: TextOverflow.ellipsis,
                                                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                                                  ),
                                                  StatusPill(label: '${idea.width}×${idea.height}', color: context.colors.primary),
                                                  IconButton(
                                                    tooltip: isStarred ? 'Unstar idea' : 'Star idea',
                                                    visualDensity: VisualDensity.compact,
                                                    icon: Icon(isStarred ? Icons.star_rounded : Icons.star_outline_rounded,
                                                        size: 20, color: isStarred ? Colors.amber : null),
                                                    onPressed: () => starIdea(idea.id),
                                                  ),
                                                ],
                                              ),
                                              const SizedBox(height: 4),
                                              Text(idea.prompt, maxLines: 3, overflow: TextOverflow.ellipsis,
                                                  style: TextStyle(fontSize: 12.5, height: 1.35, color: context.colors.onSurface.withValues(alpha: 0.7))),
                                            ],
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ] else
                Expanded(
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    itemCount: starters.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (ctx, i) => StudioCard(
                      onTap: () {
                        Navigator.pop(ctx);
                        onStarter(starters[i]);
                      },
                      padding: const EdgeInsets.all(14),
                      child: Text(starters[i], style: const TextStyle(fontSize: 13.5, height: 1.4)),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    ),
  );
  searchCtrl.dispose();
}
