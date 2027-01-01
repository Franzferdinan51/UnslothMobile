import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api_client.dart';
import '../core/app_state.dart';
import '../core/models.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import 'settings_advanced_page.dart';
import 'system_page.dart';
import 'pairing_page.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> with AutomaticKeepAliveClientMixin {
  List<ApiKeyItem> _keys = [];
  bool _loadingKeys = true;
  String? _keysError;

  @override
  bool get wantKeepAlive => true;

  bool _notifGranted = false;

  @override
  void initState() {
    super.initState();
    _loadKeys();
    _refreshNotifPermission();
  }

  Future<void> _refreshNotifPermission() async {
    final n = context.read<AppState>().replyNotifier;
    final ok = await n.permissionGranted();
    if (mounted) setState(() => _notifGranted = ok);
  }

  Future<void> _loadKeys() async {
    final api = context.read<AppState>().api;
    if (api == null) return;
    setState(() {
      _loadingKeys = true;
      _keysError = null;
    });
    try {
      final k = await api.apiKeys();
      if (!mounted) return;
      setState(() {
        _keys = k;
        _loadingKeys = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingKeys = false;
        _keysError = e is StudioApiException ? e.message : e.toString();
      });
    }
  }

  Future<void> _createKey() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('Create API key'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Key name', hintText: 'Unsloth mobile'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: const Text('Create')),
        ],
      ),
    );
    if (name == null || name.isEmpty || !mounted) return;
    try {
      final key = await context.read<AppState>().api!.createApiKey(name);
      if (!mounted) return;
      await _loadKeys();
      if (!mounted) return;
      if (key.isNotEmpty) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('API key created'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Copy this key now — the server only shows it once.', style: TextStyle(fontSize: 13)),
                const SizedBox(height: 10),
                SelectableText(key, style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5)),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: key));
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: const Text('Copy'),
              ),
              FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Done')),
            ],
          ),
        );
      }
    } catch (e) {
      if (mounted) toast(context, e is StudioApiException ? e.message : 'Could not create key: $e');
    }
  }

  Future<void> _revoke(ApiKeyItem k) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Revoke API key?'),
        content: Text('“${k.name}” (${k.prefix}…) stops working immediately on every device using it.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: StudioColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Revoke'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await context.read<AppState>().api!.revokeApiKey(k.id);
      await _loadKeys();
      if (mounted) toast(context, 'Key revoked');
    } catch (e) {
      if (mounted) toast(context, e is StudioApiException ? e.message : 'Revoke failed: $e');
    }
  }

  Future<void> _signOut() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sign out?'),
        content: const Text('The app forgets the stored key for this server. You can pair again with a key or password.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sign out')),
        ],
      ),
    );
    if (ok == true && mounted) {
      await context.read<AppState>().signOut();
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final app = context.watch<AppState>();
    final scheme = context.colors;

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
        children: [
          const SectionHeader('Appearance'),
          StudioCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Theme', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 10),
                SegmentedButton<ThemeMode>(
                  segments: const [
                    ButtonSegment(value: ThemeMode.system, label: Text('System'), icon: Icon(Icons.brightness_auto_rounded, size: 16)),
                    ButtonSegment(value: ThemeMode.light, label: Text('Light'), icon: Icon(Icons.light_mode_outlined, size: 16)),
                    ButtonSegment(value: ThemeMode.dark, label: Text('Dark'), icon: Icon(Icons.dark_mode_outlined, size: 16)),
                  ],
                  selected: {app.themeMode},
                  onSelectionChanged: (v) => app.setThemeMode(v.first),
                ),
                const SizedBox(height: 16),
                const Text('Palette', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 12,
                  children: [
                    for (final p in studioPalettes)
                      _PaletteDot(
                        palette: p,
                        selected: app.palette.id == p.id,
                        onTap: () => app.setPalette(p),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  app.palette.name,
                  style: TextStyle(fontSize: 12, color: scheme.onSurface.withValues(alpha: 0.55)),
                ),
              ],
            ),
          ),
          const SectionHeader('Notifications'),
          StudioCard(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
            child: ListenableBuilder(
              listenable: app.replyNotifier,
              builder: (context, _) {
                final n = app.replyNotifier;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: n.enabled,
                      onChanged: (v) async {
                        await n.setEnabled(v);
                        if (v) {
                          var ok = await n.permissionGranted();
                          if (!ok) ok = await n.requestPermission();
                          if (mounted) setState(() => _notifGranted = ok);
                          if (context.mounted && !ok) {
                            toast(context, 'Notifications are blocked — allow them for Unsloth Studio in system settings');
                          }
                        } else if (mounted) {
                          setState(() => _notifGranted = false);
                        }
                      },
                      title: const Text('Reply notifications', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                      subtitle: const Text(
                        'Alert me when a reply finishes while the app is in the background. Tap the alert to open that chat.',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                    if (n.enabled && !_notifGranted)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                'System notifications are off for this app.',
                                style: TextStyle(fontSize: 12, color: scheme.onSurface.withValues(alpha: 0.6)),
                              ),
                            ),
                            TextButton(
                              onPressed: () async {
                                final ok = await n.requestPermission();
                                if (mounted) setState(() => _notifGranted = ok);
                              },
                              child: const Text('Allow'),
                            ),
                          ],
                        ),
                      ),
                    Row(
                      children: [
                        TextButton.icon(
                          onPressed: () async {
                            final n2 = app.replyNotifier;
                            if (!n2.enabled) await n2.setEnabled(true);
                            var ok = await n2.permissionGranted();
                            if (!ok) ok = await n2.requestPermission();
                            if (mounted) setState(() => _notifGranted = ok);
                            if (!ok) {
                              if (context.mounted) {
                                toast(context, 'Notifications are blocked — allow them for Unsloth Studio in system settings');
                              }
                              return;
                            }
                            final sent = await n2.showTest();
                            if (context.mounted) toast(context, sent ? 'Test notification sent' : 'Could not post a notification');
                          },
                          icon: const Icon(Icons.notifications_active_outlined, size: 16),
                          label: const Text('Send test'),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Android also shows a silent ongoing notice while a reply is generating in the background.',
                            style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.5)),
                          ),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
          const SectionHeader('Server'),
          StudioCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(app.active?.name ?? '—', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                          const SizedBox(height: 2),
                          Text(app.active?.url ?? '', style: TextStyle(fontSize: 12, color: scheme.onSurface.withValues(alpha: 0.55))),
                        ],
                      ),
                    ),
                    StatusPill(
                      label: app.connected ? 'Connected' : 'Offline',
                      color: app.connected ? StudioColors.success : StudioColors.warning,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                KVRow('Studio version', app.serverVersion.isEmpty ? '—' : 'v${app.serverVersion}'),
                KVRow('Paired with', app.active?.authKind == 'password' ? 'Password' : 'API key'),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () async {
                        final ok = await app.reconnect();
                        if (context.mounted) toast(context, ok ? 'Reconnected' : (app.connectError ?? 'Still offline'));
                      },
                      icon: const Icon(Icons.refresh_rounded, size: 17),
                      label: const Text('Reconnect'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const PairingPage()),
                      ),
                      icon: const Icon(Icons.swap_horiz_rounded, size: 17),
                      label: const Text('Servers'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _signOut,
                      icon: const Icon(Icons.logout_rounded, size: 17),
                      label: const Text('Sign out'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SectionHeader('Studio controls'),
          StudioCard(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Column(
              children: [
                ListTile(
                  dense: true,
                  leading: Icon(Icons.monitor_heart_outlined, size: 20, color: scheme.primary),
                  title: const Text('Host monitor', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  subtitle: const Text('GPU, memory, disk, CPU and uptime', style: TextStyle(fontSize: 11.5)),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SystemPage())),
                ),
                Divider(height: 1, color: scheme.outlineVariant),
                ListTile(
                  dense: true,
                  leading: Icon(Icons.tune_rounded, size: 20, color: scheme.primary),
                  title: const Text('Server settings', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  subtitle: const Text('Web search, limits, LAN and remote access', style: TextStyle(fontSize: 11.5)),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 20),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsAdvancedPage())),
                ),
              ],
            ),
          ),
          SectionHeader('API keys', action: _loadingKeys ? null : IconButton(
            onPressed: _createKey,
            icon: const Icon(Icons.add_rounded, size: 20),
            tooltip: 'Create API key',
          )),
          StudioCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: _loadingKeys
                ? const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator()))
                : _keysError != null
                    ? Padding(padding: const EdgeInsets.all(10), child: ErrorBox(_keysError!, onRetry: _loadKeys))
                    : _keys.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text(
                              'No API keys yet. Create one for another device or tool.',
                              style: TextStyle(fontSize: 13, color: scheme.onSurface.withValues(alpha: 0.6)),
                            ),
                          )
                        : Column(
                            children: [
                              for (final k in _keys)
                                ListTile(
                                  dense: true,
                                  leading: Icon(Icons.vpn_key_outlined, size: 19, color: scheme.onSurface.withValues(alpha: 0.6)),
                                  title: Text(k.name, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                                  subtitle: Text(
                                    '${k.prefix}…  ·  ${k.lastUsedAt == null ? 'never used' : 'used ${k.lastUsedAt!.split('T').first}'}',
                                    style: const TextStyle(fontSize: 11.5),
                                  ),
                                  trailing: k.active
                                      ? IconButton(
                                          icon: const Icon(Icons.delete_outline_rounded, size: 19),
                                          onPressed: () => _revoke(k),
                                          tooltip: 'Revoke',
                                        )
                                      : const StatusPill(label: 'Revoked', color: StudioColors.warning),
                                ),
                            ],
                          ),
          ),
          const SectionHeader('About'),
          StudioCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const StudioMark(size: 34),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Unsloth Studio', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
                          Text('Mobile client · v1.0.0', style: TextStyle(fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.55))),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  'A native Android and iOS client for your own Unsloth Studio server: chat with local models, '
                  'manage and download models, watch training live, export checkpoints and monitor the host.',
                  style: TextStyle(fontSize: 12.5, height: 1.45, color: scheme.onSurface.withValues(alpha: 0.65)),
                ),
                const SizedBox(height: 8),
                Text(
                  'Built on Unsloth Studio\'s open API and design language. Unsloth, Unsloth Studio and the Unsloth '
                  'logo belong to Unsloth AI; this is a community client, not an official Unsloth app.',
                  style: TextStyle(fontSize: 11.5, height: 1.4, color: scheme.onSurface.withValues(alpha: 0.5)),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 4,
                  children: [
                    TextButton.icon(
                      onPressed: () => _openLink('https://github.com/unslothai/unsloth'),
                      icon: const Icon(Icons.code_rounded, size: 15),
                      label: const Text('Unsloth on GitHub'),
                    ),
                    TextButton.icon(
                      onPressed: () => _openLink('https://unsloth.ai'),
                      icon: const Icon(Icons.public_rounded, size: 15),
                      label: const Text('unsloth.ai'),
                    ),
                    TextButton.icon(
                      onPressed: () => _openLink('https://docs.unsloth.ai'),
                      icon: const Icon(Icons.menu_book_rounded, size: 15),
                      label: const Text('Docs'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
  Future<void> _openLink(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: url));
      if (mounted) toast(context, 'Link copied');
    }
  }
}

class _PaletteDot extends StatelessWidget {
  final StudioPalette palette;
  final bool selected;
  final VoidCallback onTap;

  const _PaletteDot({required this.palette, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: palette.swatch,
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? context.colors.onSurface : Colors.transparent,
                width: 2.4,
              ),
              boxShadow: [
                if (selected && palette.swatch.computeLuminance() < 0.5)
                  const BoxShadow(color: Color(0x22000000), blurRadius: 4),
              ],
            ),
            child: selected
                ? Icon(
                    Icons.check_rounded,
                    size: 20,
                    color: palette.swatch.computeLuminance() > 0.6 ? Colors.black : Colors.white,
                  )
                : null,
          ),
          const SizedBox(height: 5),
          SizedBox(
            width: 64,
            child: Text(
              palette.name,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10,
                height: 1.15,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: context.colors.onSurface.withValues(alpha: selected ? 0.9 : 0.55),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
