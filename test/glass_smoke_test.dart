import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unsloth_studio/theme/app_theme.dart';
import 'package:unsloth_studio/ui/glass.dart';

void main() {
  testWidgets('Liquid Glass surfaces build on a phone viewport without overflow', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    expect(isGlassPlatform, isTrue);

    await tester.pumpWidget(MaterialApp(
      theme: buildStudioTheme(brightness: Brightness.dark, palette: studioPalettes.first, glass: true),
      home: AmbientBackdrop(
        child: Scaffold(
          body: ListView(
            padding: const EdgeInsets.all(14),
            children: const [
              GlassSurface(
                padding: EdgeInsets.all(14),
                child: Text('Assistant bubble with a glass surface'),
              ),
              SizedBox(height: 12),
              GlassSurface(
                radius: 16,
                tint: 0.42,
                shadow: false,
                padding: EdgeInsets.all(10),
                child: Text('Web search · Huber Heights Ohio weather'),
              ),
            ],
          ),
          bottomNavigationBar: SafeArea(
            top: false,
            minimum: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            child: GlassSurface(
              radius: 30,
              blur: 30,
              tint: 0.72,
              padding: const EdgeInsets.all(4),
              child: NavigationBar(
                selectedIndex: 0,
                onDestinationSelected: (_) {},
                backgroundColor: Colors.transparent,
                elevation: 0,
                height: 58,
                destinations: const [
                  NavigationDestination(icon: Icon(Icons.chat_bubble_outline_rounded), label: 'Chat'),
                  NavigationDestination(icon: Icon(Icons.memory_outlined), label: 'Models'),
                  NavigationDestination(icon: Icon(Icons.bolt_outlined), label: 'Train'),
                  NavigationDestination(icon: Icon(Icons.auto_awesome_outlined), label: 'Create'),
                  NavigationDestination(icon: Icon(Icons.explore_outlined), label: 'Explore'),
                  NavigationDestination(icon: Icon(Icons.tune_outlined), label: 'Settings'),
                ],
              ),
            ),
          ),
        ),
      ),
    ));

    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('Assistant bubble with a glass surface'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });
}
