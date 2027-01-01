import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/app_theme.dart';
import 'genui_blocks.dart';
import 'genui_parse.dart';

export 'genui_parse.dart' show genUiSystemPrompt, GenUiSegment, splitGenUi, decodeJsonTolerant;

/// Renders an assistant message: markdown text (with rich code blocks that
/// have a copy button) and native GenUI cards for ```genui blocks.
class GenUiRichText extends StatelessWidget {
  final String data;
  final bool selectable;
  final bool streaming;
  final MarkdownStyleSheet styleSheet;
  final ValueChanged<String>? onPrompt;

  const GenUiRichText({
    super.key,
    required this.data,
    this.selectable = true,
    this.streaming = false,
    required this.styleSheet,
    this.onPrompt,
  });

  @override
  Widget build(BuildContext context) {
    final segs = splitGenUi(data, streaming: streaming);
    if (segs.length == 1 && !segs.first.isGenUi && !segs.first.pending) {
      return MarkdownBody(
        data: segs.first.markdown ?? data,
        selectable: selectable,
        styleSheet: styleSheet,
        builders: {'code': _CodeBlockBuilder()},
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < segs.length; i++)
          Padding(
            padding: EdgeInsets.only(bottom: i == segs.length - 1 ? 0 : 6),
            child: segs[i].pending
                ? const GenUiBuildingTile()
                : segs[i].isGenUi
                    ? GenUiCard(rawJson: segs[i].genUi!, onPrompt: onPrompt)
                    : MarkdownBody(
                        data: segs[i].markdown!,
                        selectable: selectable,
                        styleSheet: styleSheet,
                        builders: {'code': _CodeBlockBuilder()},
                      ),
          ),
      ],
    );
  }
}

/// Skeleton shown while the model is still writing a ```genui block.
class GenUiBuildingTile extends StatelessWidget {
  const GenUiBuildingTile({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.primary.withValues(alpha: 0.18)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2, color: scheme.primary.withValues(alpha: 0.8)),
          ),
          const SizedBox(width: 10),
          Text(
            'Building a visual…',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: scheme.onSurface.withValues(alpha: 0.6)),
          ),
        ],
      ),
    );
  }
}

/// Fenced code blocks get a header bar with the language and a copy button.
class _CodeBlockBuilder extends MarkdownElementBuilder {
  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    dynamic element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final code = (element.attributes['class'] as String?)?.replaceFirst('language-', '') ?? '';
    final text = (element.textContent as String).replaceAll(RegExp(r'\n+$'), '');
    if (text.trim().isEmpty) return const SizedBox.shrink();
    final scheme = context.colors;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.7))),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    code.isEmpty ? 'code' : code,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.3,
                      color: scheme.onSurface.withValues(alpha: 0.55),
                    ),
                  ),
                ),
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(text: text));
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.copy_rounded, size: 13, color: scheme.onSurface.withValues(alpha: 0.6)),
                        const SizedBox(width: 4),
                        Text(
                          'Copy',
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: scheme.onSurface.withValues(alpha: 0.6)),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(10),
            child: SizedBox(
              width: double.infinity,
              child: SelectableText(
                text,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5, height: 1.45),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// GenUI card
// ---------------------------------------------------------------------------

class GenUiCard extends StatelessWidget {
  final String rawJson;
  final ValueChanged<String>? onPrompt;

  const GenUiCard({super.key, required this.rawJson, this.onPrompt});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colors;
    final spec = decodeJsonTolerant(rawJson);
    if (spec == null) {
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: scheme.surfaceContainer,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Row(
          children: [
            Icon(Icons.error_outline_rounded, size: 18, color: scheme.onSurface.withValues(alpha: 0.55)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                "Couldn't render this GenUI block",
                style: TextStyle(fontSize: 12.5, color: scheme.onSurface.withValues(alpha: 0.6)),
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              iconSize: 16,
              tooltip: 'Copy raw JSON',
              onPressed: () => Clipboard.setData(ClipboardData(text: rawJson)),
              icon: Icon(Icons.copy_rounded, color: scheme.onSurface.withValues(alpha: 0.55)),
            ),
          ],
        ),
      );
    }

    final title = gstr(spec, 'title');
    final subtitle = gstr(spec, 'subtitle');
    final sections = gmaps(spec['sections']);
    final actions = gmaps(spec['actions']);

    final children = <Widget>[];
    if ((title ?? '').isNotEmpty) {
      children.add(Text(title!, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, letterSpacing: -0.2)));
    }
    if ((subtitle ?? '').isNotEmpty) {
      children.add(Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Text(
          subtitle!,
          style: TextStyle(fontSize: 12.5, height: 1.35, color: scheme.onSurface.withValues(alpha: 0.6)),
        ),
      ));
    }
    for (final s in sections) {
      final w = buildGenUiSection(context, s, onPrompt: onPrompt);
      if (w != null) {
        children.add(Padding(padding: const EdgeInsets.only(top: 10), child: w));
      }
    }
    if (actions.isNotEmpty) {
      children.add(Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final a in actions) _action(context, a),
          ],
        ),
      ));
    }
    if (children.isEmpty) {
      children.add(Text(
        'Empty visual',
        style: TextStyle(fontSize: 12.5, color: scheme.onSurface.withValues(alpha: 0.55)),
      ));
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.primary.withValues(alpha: 0.28)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: context.isDark ? 0.25 : 0.05),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
    );
  }

  Widget _action(BuildContext context, Map a) {
    final scheme = context.colors;
    final label = gstr(a, 'label') ?? 'Action';
    final url = gstr(a, 'url');
    final prompt = gstr(a, 'prompt');
    return FilledButton.tonal(
      style: FilledButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      onPressed: () async {
        if (url != null && url.isNotEmpty) {
          final uri = Uri.tryParse(url);
          if (uri != null) {
            try {
              await launchUrl(uri, mode: LaunchMode.externalApplication);
            } catch (_) {
              await Clipboard.setData(ClipboardData(text: url));
            }
          }
        } else if (prompt != null && prompt.isNotEmpty) {
          onPrompt?.call(prompt);
        }
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            url != null && url.isNotEmpty ? Icons.open_in_new_rounded : Icons.arrow_forward_rounded,
            size: 14,
            color: scheme.primary,
          ),
          const SizedBox(width: 6),
          Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis)),
        ],
      ),
    );
  }
}
