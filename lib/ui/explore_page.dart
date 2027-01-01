import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../widgets/common.dart';
import 'characters_page.dart';
import 'knowledge_page.dart';
import 'library_page.dart';
import 'recipes_page.dart';
import 'system_page.dart';
import 'tools_page.dart';

class ExplorePage extends StatelessWidget {
  const ExplorePage({super.key});

  @override
  Widget build(BuildContext context) {
    final groups = <(String, List<_ExploreEntry>)>[
      ('Create & personas', [
        _ExploreEntry(Icons.library_books_outlined, 'Library', 'Generated media & saved items', StudioColors.info, (_) => const LibraryPage()),
        _ExploreEntry(Icons.face_outlined, 'Characters', 'Personas & assistant templates', StudioColors.info, (_) => const CharactersPage()),
      ]),
      ('Knowledge & data', [
        _ExploreEntry(Icons.collections_bookmark_outlined, 'Knowledge', 'Knowledge bases & retrieval test', StudioColors.success, (_) => const KnowledgePage()),
        _ExploreEntry(Icons.account_tree_outlined, 'Recipes', 'Data recipes & synthetic jobs', StudioColors.warning, (_) => const RecipesPage()),
      ]),
      ('Prompts & extensions', [
        _ExploreEntry(Icons.edit_note_outlined, 'Prompts', 'Saved prompt templates', StudioColors.info, (_) => const PromptsPage()),
        _ExploreEntry(Icons.extension_outlined, 'Skills', 'Installed agent skills', StudioColors.success, (_) => const SkillsPage()),
      ]),
      ('Connections & host', [
        _ExploreEntry(Icons.dns_outlined, 'MCP Servers', 'MCP tools & server connections', StudioColors.info, (_) => const McpServersPage()),
        _ExploreEntry(Icons.monitor_heart_outlined, 'System Monitor', 'CPU, GPU, memory & usage', StudioColors.danger, (_) => const SystemPage()),
      ]),
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('Explore')),
      body: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Tools & studio extras', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.3)),
                const SizedBox(height: 4),
                Text(
                  'Everything around your chats, generations and training runs.',
                  style: TextStyle(fontSize: 13, color: context.colors.onSurface.withValues(alpha: 0.6)),
                ),
              ],
            ),
          ),
          for (final g in groups) ...[
            SectionHeader(g.$1),
            LayoutBuilder(
              builder: (ctx, constraints) {
                final w = ((constraints.maxWidth - 10) / 2).floorToDouble();
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final e in g.$2)
                      SizedBox(width: w, height: 134, child: _ExploreCard(entry: e)),
                  ],
                );
              },
            ),
            const SizedBox(height: 12),
          ],
        ],
      ),
    );
  }
}

class _ExploreEntry {
  final IconData icon;
  final String title;
  final String subtitle;
  final Color accent;
  final WidgetBuilder builder;

  const _ExploreEntry(this.icon, this.title, this.subtitle, this.accent, this.builder);
}

class _ExploreCard extends StatelessWidget {
  final _ExploreEntry entry;

  const _ExploreCard({required this.entry});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    return StudioCard(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: entry.builder)),
      padding: const EdgeInsets.all(12),
      borderColor: entry.accent.withValues(alpha: 0.22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: entry.accent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(entry.icon, size: 19, color: entry.accent),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(entry.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
                const SizedBox(height: 2),
                Expanded(
                  child: Text(entry.subtitle, maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, height: 1.25, color: scheme.onSurface.withValues(alpha: 0.58))),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
