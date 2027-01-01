import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api_client.dart';
import '../widgets/common.dart';

/// Saves generated / library media to the device.
///
/// Tries `FilePicker.saveFile` (v13: `saveFile({fileName, bytes, mimeType})`
/// -> `Future<Uri?>`) first so the user picks a location. If the platform
/// has no save dialog (or the user cancels), falls back to writing the bytes
/// to the app temp directory and shows the full path in a snackbar with a
/// Copy action. Never throws — failures are surfaced as a toast.
Future<void> saveMediaBytes(
  BuildContext context,
  StudioApi api, {
  required String url,
  required String fileName,
  required String mimeType,
}) async {
  Uint8List bytes;
  try {
    bytes = await api.fetchBytes(url);
  } catch (e) {
    if (context.mounted) {
      toast(context, e is StudioApiException ? e.message : 'Could not download media: $e');
    }
    return;
  }
  if (!context.mounted) return;
  try {
    final saved = await FilePicker.saveFile(fileName: fileName, bytes: bytes, mimeType: mimeType);
    if (saved != null) {
      if (context.mounted) toast(context, 'Saved to ${saved.toString()}');
      return;
    }
    // User cancelled the dialog, or the platform has no save dialog.
  } catch (_) {
    // Fall through to the temp-directory fallback.
  }
  if (!context.mounted) return;
  try {
    final dir = Directory('${Directory.systemTemp.path}/unsloth_studio');
    if (!await dir.exists()) await dir.create(recursive: true);
    final file = File('${dir.path}/$fileName');
    await file.writeAsBytes(bytes, flush: true);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Saved to ${file.path}'),
          action: SnackBarAction(
            label: 'Copy path',
            onPressed: () => Clipboard.setData(ClipboardData(text: file.path)),
          ),
        ),
      );
  } catch (e) {
    if (context.mounted) toast(context, 'Could not save file: $e');
  }
}

/// Saves already-downloaded bytes (e.g. a speech result kept in memory).
Future<void> saveMediaBytesDirect(
  BuildContext context, {
  required Uint8List bytes,
  required String fileName,
  required String mimeType,
}) async {
  try {
    final saved = await FilePicker.saveFile(fileName: fileName, bytes: bytes, mimeType: mimeType);
    if (saved != null) {
      if (context.mounted) toast(context, 'Saved to ${saved.toString()}');
      return;
    }
  } catch (_) {
    // Fall through to the temp-directory fallback.
  }
  if (!context.mounted) return;
  try {
    final dir = Directory('${Directory.systemTemp.path}/unsloth_studio');
    if (!await dir.exists()) await dir.create(recursive: true);
    final file = File('${dir.path}/$fileName');
    await file.writeAsBytes(bytes, flush: true);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Saved to ${file.path}'),
          action: SnackBarAction(
            label: 'Copy path',
            onPressed: () => Clipboard.setData(ClipboardData(text: file.path)),
          ),
        ),
      );
  } catch (e) {
    if (context.mounted) toast(context, 'Could not save file: $e');
  }
}
