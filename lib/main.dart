import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'core/app_state.dart';
import 'theme/app_theme.dart';
import 'ui/glass.dart';
import 'ui/home_shell.dart';
import 'ui/pairing_page.dart';
import 'widgets/common.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // Gallery, video and GenUI images load lazily by default; give the shared
  // image cache a sensible ceiling so heavy media browsing stays smooth on
  // phones without letting decoded bitmaps balloon memory.
  final imageCache = PaintingBinding.instance.imageCache;
  imageCache.maximumSize = 300;
  imageCache.maximumSizeBytes = 200 << 20;
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
  ));
  final app = AppState();
  runApp(
    ChangeNotifierProvider.value(
      value: app,
      child: const UnslothApp(),
    ),
  );
  // Restore paired servers, theme and try to reconnect in the background.
  app.init();
}

class UnslothApp extends StatelessWidget {
  const UnslothApp({super.key});

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    return MaterialApp(
      title: 'Unsloth Studio',
      navigatorKey: app.navigatorKey,
      debugShowCheckedModeBanner: false,
      themeMode: app.themeMode,
      theme: buildStudioTheme(brightness: Brightness.light, palette: app.palette, glass: isGlassPlatform),
      darkTheme: buildStudioTheme(brightness: Brightness.dark, palette: app.palette, glass: isGlassPlatform),
      builder: (context, child) => AmbientBackdrop(child: child ?? const SizedBox.shrink()),
      home: !app.ready
          ? const _Splash()
          : app.connected && app.api != null
              ? const HomeShell()
              : (app.connecting && app.api == null && app.connectError == null && app.active != null
                  ? const _Splash()
                  : const PairingPage()),
    );
  }
}

class _Splash extends StatelessWidget {
  const _Splash();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            StudioMark(size: 64),
            SizedBox(height: 18),
            Text('Unsloth Studio', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            SizedBox(height: 14),
            SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
          ],
        ),
      ),
    );
  }
}
