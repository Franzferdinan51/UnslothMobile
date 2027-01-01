import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../theme/app_theme.dart';
import 'chat_page.dart';
import 'create_page.dart';
import 'glass.dart';
import 'explore_page.dart';
import 'models_page.dart';
import 'settings_page.dart';
import 'train_page.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<AppState>().flushPendingAlertThread();
    });
  }

  static const _dests = <NavigationDestination>[
    NavigationDestination(icon: Icon(Icons.chat_bubble_outline_rounded), selectedIcon: Icon(Icons.chat_bubble_rounded), label: 'Chat'),
    NavigationDestination(icon: Icon(Icons.memory_outlined), selectedIcon: Icon(Icons.memory_rounded), label: 'Models'),
    NavigationDestination(icon: Icon(Icons.bolt_outlined), selectedIcon: Icon(Icons.bolt_rounded), label: 'Train'),
    NavigationDestination(icon: Icon(Icons.auto_awesome_outlined), selectedIcon: Icon(Icons.auto_awesome_rounded), label: 'Create'),
    NavigationDestination(icon: Icon(Icons.explore_outlined), selectedIcon: Icon(Icons.explore_rounded), label: 'Explore'),
    NavigationDestination(icon: Icon(Icons.tune_outlined), selectedIcon: Icon(Icons.tune_rounded), label: 'Settings'),
  ];

  static const _pages = <Widget>[
    ChatPage(),
    ModelsPage(),
    TrainPage(),
    CreatePage(),
    ExplorePage(),
    SettingsPage(),
  ];

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final scheme = context.colors;
    return Scaffold(
      body: Column(
        children: [
          if (!app.connected)
            Material(
              color: StudioColors.warning.withValues(alpha: 0.14),
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                  child: Row(
                    children: [
                      const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: StudioColors.warning)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          app.connecting
                              ? 'Reconnecting to ${app.active?.name ?? 'Studio'}…'
                              : 'Offline — ${app.connectError ?? 'server unreachable'}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: scheme.onSurface),
                        ),
                      ),
                      TextButton(
                        onPressed: app.connecting ? null : () => app.reconnect(),
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 30),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        child: const Text('Retry', style: TextStyle(fontSize: 12.5)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          Expanded(
            child: IndexedStack(
              index: _index,
              children: _pages,
            ),
          ),
        ],
      ),
      bottomNavigationBar: isGlassPlatform
          ? SafeArea(
              top: false,
              minimum: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: GlassSurface(
                radius: 30,
                blur: 30,
                tint: 0.72,
                padding: const EdgeInsets.all(4),
                child: NavigationBar(
                  selectedIndex: _index,
                  onDestinationSelected: (i) => setState(() => _index = i),
                  backgroundColor: Colors.transparent,
                  elevation: 0,
                  height: 58,
                  destinations: _dests,
                ),
              ),
            )
          : NavigationBar(
              selectedIndex: _index,
              onDestinationSelected: (i) => setState(() => _index = i),
              destinations: _dests,
            ),
    );
  }
}
