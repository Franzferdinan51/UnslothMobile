import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../core/api_client.dart';
import '../core/models.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';

class PairingPage extends StatefulWidget {
  const PairingPage({super.key});

  @override
  State<PairingPage> createState() => _PairingPageState();
}

class _PairingPageState extends State<PairingPage> {
  final _urlController = TextEditingController();
  final _secretController = TextEditingController();
  final _userController = TextEditingController(text: 'unsloth');
  final _nameController = TextEditingController();
  String _authKind = 'key';
  bool _obscure = true;
  String? _error;
  bool _busy = false;
  bool _pairing = false;

  @override
  void dispose() {
    _urlController.dispose();
    _secretController.dispose();
    _userController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    if (_busy) return;
    final app = context.read<AppState>();
    setState(() {
      _busy = true;
      _error = null;
    });
    final err = await app.pair(
      url: _urlController.text,
      token: _authKind == 'key' ? _secretController.text : '',
      username: _userController.text,
      password: _authKind == 'password' ? _secretController.text : '',
      name: _nameController.text,
      authKind: _authKind,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = err;
    });
    if (err == null) {
      _secretController.clear();
    }
  }

  Future<void> _scan() async {
    // Guard against rapid double-taps opening two scanners (or two pair()
    // calls) in parallel.
    if (_pairing || _busy) return;
    _pairing = true;
    String? result;
    try {
      result = await Navigator.of(context).push<String>(
        MaterialPageRoute(builder: (_) => const QrScanPage()),
      );
    } finally {
      _pairing = false;
    }
    if (result == null || !mounted) return;
    final parsed = AppState.parsePairing(result);
    if (parsed.url.isEmpty) {
      setState(() => _error = 'That QR code does not contain a Studio address');
      return;
    }
    _urlController.text = parsed.url;
    if (parsed.name.isNotEmpty) _nameController.text = parsed.name;
    if (parsed.token.isNotEmpty) {
      _authKind = 'key';
      _secretController.text = parsed.token;
      await _connect();
    } else {
      setState(() {
        _error = null;
      });
      if (mounted) {
        toast(context, 'Address filled in — add your API key, then Connect');
      }
    }
  }

  Future<void> _confirmRemove(ServerConfig s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove server?'),
        content: Text('Forget ${s.name} (${s.url}) and its stored key on this phone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
        ],
      ),
    );
    if (ok == true && mounted) {
      await context.read<AppState>().removeServer(s);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final scheme = context.colors;

    return Scaffold(
      body: SafeArea(
        child: ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: const EdgeInsets.fromLTRB(20, 28, 20, 40),
          children: [
            Row(
              children: [
                const StudioMark(size: 58),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Unsloth Studio',
                        style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700, letterSpacing: -0.6),
                      ),
                      Text(
                        'Train, run and export open models — from your phone.',
                        style: TextStyle(fontSize: 13, color: scheme.onSurface.withValues(alpha: 0.6)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 26),

            if (app.servers.isNotEmpty) ...[
              const SectionHeader('Paired servers'),
              if (app.connectError != null && !app.connecting)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: ErrorBox(
                    app.connectError!,
                    onRetry: app.active == null ? null : () => app.selectServer(app.active!),
                  ),
                ),
              for (final s in app.servers)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _ServerRow(
                    server: s,
                    active: app.active?.id == s.id,
                    connected: app.active?.id == s.id && app.connected,
                    connecting: app.active?.id == s.id && app.connecting,
                    onTap: () {
                      _urlController.text = s.url;
                      _nameController.text = s.name;
                      app.selectServer(s);
                    },
                    onRemove: () => _confirmRemove(s),
                  ),
                ),
              const SizedBox(height: 8),
            ],

            StudioCard(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.link_rounded, size: 18),
                      SizedBox(width: 8),
                      Text('Pair a server', style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700)),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Unsloth Studio runs on your computer. Point the app at its address — Tailscale, LAN, or a tunnel URL.',
                    style: TextStyle(fontSize: 12.5, height: 1.4, color: scheme.onSurface.withValues(alpha: 0.6)),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _urlController,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: 'Server address',
                      hintText: '100.x.x.x:8888 or 192.168.1.50:8888',
                      prefixIcon: Icon(Icons.dns_rounded, size: 20),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _nameController,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: 'Name (optional)',
                      hintText: 'Mac Studio',
                      prefixIcon: Icon(Icons.label_outline_rounded, size: 20),
                    ),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: 'key', label: Text('API key'), icon: Icon(Icons.key_rounded, size: 16)),
                        ButtonSegment(value: 'password', label: Text('Password'), icon: Icon(Icons.lock_outline_rounded, size: 16)),
                      ],
                      selected: {_authKind},
                      onSelectionChanged: (v) => setState(() {
                        _authKind = v.first;
                        _error = null;
                      }),
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_authKind == 'password') ...[
                    TextField(
                      controller: _userController,
                      autocorrect: false,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        labelText: 'Username',
                        prefixIcon: Icon(Icons.person_outline_rounded, size: 20),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  TextField(
                    controller: _secretController,
                    obscureText: _obscure,
                    autocorrect: false,
                    enableSuggestions: false,
                    onSubmitted: (_) => _busy ? null : _connect(),
                    decoration: InputDecoration(
                      labelText: _authKind == 'key' ? 'API key' : 'Password',
                      hintText: _authKind == 'key' ? 'sk-… from Studio → Settings → API keys' : 'Studio login',
                      prefixIcon: const Icon(Icons.vpn_key_outlined, size: 20),
                      suffixIcon: IconButton(
                        icon: Icon(_obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 20),
                        onPressed: () => setState(() => _obscure = !_obscure),
                      ),
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    ErrorBox(_error!, onRetry: _busy ? null : _connect),
                  ],
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _busy || app.connecting ? null : _connect,
                      icon: _busy
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.bolt_rounded, size: 19),
                      label: Text(_busy || app.connecting ? 'Connecting…' : 'Connect'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _scan,
                      icon: const Icon(Icons.qr_code_scanner_rounded, size: 19),
                      label: const Text('Scan pairing QR code'),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            _HintCard(
              icon: Icons.key_rounded,
              title: 'Where is my API key?',
              body: 'On your computer open Unsloth Studio → Settings → API keys → Create key, then paste it here. '
                  'Or sign in with the username and password you use for Studio.',
            ),
            const SizedBox(height: 10),
            _HintCard(
              icon: Icons.wifi_tethering_rounded,
              title: 'Not on the same Wi-Fi?',
              body: 'The address shown in Studio works over Tailscale (100.x.y.z) or a tunnel. '
                  'Keep Studio running on the computer while you use the app.',
            ),
          ],
        ),
      ),
    );
  }
}

class _ServerRow extends StatelessWidget {
  final ServerConfig server;
  final bool active;
  final bool connected;
  final bool connecting;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  const _ServerRow({
    required this.server,
    required this.active,
    required this.connected,
    required this.connecting,
    required this.onTap,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    return StudioCard(
      onTap: onTap,
      borderColor: active ? scheme.primary.withValues(alpha: 0.5) : null,
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(Icons.dns_rounded, color: scheme.primary, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(server.name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5)),
                const SizedBox(height: 2),
                Text(
                  server.url.replaceFirst(RegExp(r'^https?://'), ''),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: scheme.onSurface.withValues(alpha: 0.55)),
                ),
                if (!connected && !connecting)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      active ? 'Not connected — tap to retry' : 'Tap to connect',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: active ? StudioColors.warning : scheme.primary,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (connecting)
            const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
          else if (active && connected)
            const StatusPill(label: 'Connected', color: StudioColors.success)
          else ...[
            IconButton(
              icon: const Icon(Icons.refresh_rounded, size: 20),
              onPressed: onTap,
              tooltip: active ? 'Reconnect' : 'Connect',
            ),
            IconButton(
              icon: const Icon(Icons.delete_outline_rounded, size: 20),
              onPressed: onRemove,
              tooltip: 'Remove',
            ),
          ],
        ],
      ),
    );
  }
}

class _HintCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;

  const _HintCard({required this.icon, required this.title, required this.body});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 17, color: scheme.onSurface.withValues(alpha: 0.45)),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: RichText(
            text: TextSpan(
              style: TextStyle(fontSize: 12.5, height: 1.45, color: scheme.onSurface.withValues(alpha: 0.6)),
              children: [
                TextSpan(text: '$title  ', style: TextStyle(fontWeight: FontWeight.w700, color: scheme.onSurface.withValues(alpha: 0.8))),
                TextSpan(text: body),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Camera QR scanner. Pops the scanned payload as a String.
class QrScanPage extends StatefulWidget {
  const QrScanPage({super.key});

  @override
  State<QrScanPage> createState() => _QrScanPageState();
}

class _QrScanPageState extends State<QrScanPage> {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.noDuplicates,
    formats: const [BarcodeFormat.qrCode],
  );
  bool _handled = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue;
      if (raw != null && raw.trim().isNotEmpty) {
        _handled = true;
        Navigator.of(context).pop(raw.trim());
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Scan pairing code'),
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(controller: _controller, onDetect: _onDetect),
          Center(
            child: Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: Theme.of(context).colorScheme.primary, width: 3),
              ),
            ),
          ),
          Positioned(
            left: 24,
            right: 24,
            bottom: 48,
            child: Text(
              'Point at the QR code shown by Unsloth Studio or your pairing link.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 13, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}

String friendlyPairError(Object e) => e is StudioApiException ? e.message : e.toString();
