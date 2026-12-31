import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../widgets/common.dart';
import 'characters_page.dart';
import 'knowledge_page.dart';
import 'library_page.dart';
import 'recipes_page.dart';
import 'tools_page.dart';

class ExplorePage extends StatelessWidget {
  const ExplorePage({super.key});

  @override
  Widget build(BuildContext context) {
    final entries = <_ExploreEntry>[
      _ExploreEntry(
        icon: Icons.collections_bookmark_outlined,
        title: 'Knowledge',
        subtitle: 'Searchable knowledge bases and documents',
        builder: (_) => const KnowledgePage(),
      ),
      _ExploreEntry(
        icon: Icons.account_tree_outlined,
        title: 'Recipes',
        subtitle: 'Data recipes and running jobs',
        builder: (_) => const RecipesPage(),
      ),
      _ExploreEntry(
        icon: Icons.library_books_outlined,
        title: 'Library',
        subtitle: 'Saved items and collections',
        builder: (_) => const LibraryPage(),
      ),
      _ExploreEntry(
        icon: Icons.face_outlined,
        title: 'Characters',
        subtitle: 'Chat characters and personas',
        builder: (_) => const CharactersPage(),
      ),
      _ExploreEntry(
        icon: Icons.edit_note_outlined,
        title: 'Prompts',
        subtitle: 'Saved prompt templates',
        builder: (_) => const PromptsPage(),
      ),
      _ExploreEntry(
        icon: Icons.extension_outlined,
        title: 'Skills',
        subtitle: 'Installed skills',
        builder: (_) => const SkillsPage(),
      ),
      _ExploreEntry(
        icon: Icons.dns_outlined,
        title: 'MCP Servers',
        subtitle: 'Connected MCP servers and tools',
        builder: (_) => const McpServersPage(),
      ),
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('Explore')),
      body: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: [
          const SectionHeader('Browse'),
          for (final e in entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _ExploreCard(entry: e),
            ),
        ],
      ),
    );
  }
}

class _ExploreEntry {
  final IconData icon;
  final String title;
  final String subtitle;
  final WidgetBuilder builder;

  const _ExploreEntry({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.builder,
  });
}

class _ExploreCard extends StatelessWidget {
  final _ExploreEntry entry;

  const _ExploreCard({required this.entry});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    return StudioCard(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: entry.builder)),
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: 0.11),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(entry.icon, size: 19, color: scheme.primary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 3),
                Text(
                  entry.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.55)),
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: scheme.onSurface.withValues(alpha: 0.35)),
        ],
      ),
    );
  }
}
