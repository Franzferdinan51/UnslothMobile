import 'package:flutter/material.dart';

import '../core/follow_up_queue.dart';
import '../theme/app_theme.dart';

/// The follow-up queue shown above the composer while messages are waiting.
///
/// Each row can be steered immediately (stops the live reply and sends the
/// item now), edited back into the composer, reordered, or removed.
class FollowUpQueueBar extends StatelessWidget {
  const FollowUpQueueBar({
    super.key,
    required this.items,
    required this.sending,
    required this.onSteer,
    required this.onEdit,
    required this.onRemove,
    required this.onMove,
    required this.onRunNext,
    required this.onClear,
  });

  final List<QueuedFollowUp> items;
  final bool sending;
  final ValueChanged<QueuedFollowUp> onSteer;
  final ValueChanged<QueuedFollowUp> onEdit;
  final ValueChanged<QueuedFollowUp> onRemove;
  final void Function(QueuedFollowUp item, int delta) onMove;
  final VoidCallback onRunNext;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final scheme = context.colors;
    final n = items.length;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh.withValues(alpha: 0.72),
        border: Border(
          top: BorderSide(color: scheme.primary.withValues(alpha: 0.22)),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 6, 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(Icons.low_priority_rounded, size: 14, color: scheme.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    sending
                        ? 'QUEUED · $n waiting — next goes out when this reply finishes'
                        : 'QUEUED · $n waiting',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.4,
                      color: scheme.primary.withValues(alpha: 0.9),
                    ),
                  ),
                ),
                if (!sending)
                  TextButton(
                    onPressed: onRunNext,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 28),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text('Send next', style: TextStyle(fontSize: 12)),
                  ),
                TextButton(
                  onPressed: onClear,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 28),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    foregroundColor: scheme.onSurface.withValues(alpha: 0.6),
                  ),
                  child: const Text('Clear', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 132),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < n; i++)
                      _row(context, scheme, items[i], i, n),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, ColorScheme scheme, QueuedFollowUp item, int i, int n) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Container(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLowest.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            const SizedBox(width: 7),
            Container(
              width: 20,
              height: 20,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.14),
                shape: BoxShape.circle,
              ),
              child: Text(
                '${i + 1}',
                style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: scheme.primary),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: InkWell(
                onTap: () => onEdit(item),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  child: Text(
                    item.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: scheme.onSurface.withValues(alpha: 0.88)),
                  ),
                ),
              ),
            ),
            IconButton(
              onPressed: () => onSteer(item),
              tooltip: 'Send now (steer): stop this reply and send this',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              padding: EdgeInsets.zero,
              icon: Icon(Icons.bolt_rounded, size: 19, color: scheme.primary),
            ),
            PopupMenuButton<String>(
              tooltip: 'Queue actions',
              padding: EdgeInsets.zero,
              iconSize: 18,
              constraints: const BoxConstraints(minWidth: 160),
              icon: Icon(Icons.more_horiz_rounded, color: scheme.onSurface.withValues(alpha: 0.55)),
              onSelected: (v) {
                switch (v) {
                  case 'edit':
                    onEdit(item);
                  case 'up':
                    onMove(item, -1);
                  case 'down':
                    onMove(item, 1);
                  case 'steer':
                    onSteer(item);
                  case 'remove':
                    onRemove(item);
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'edit', height: 36, child: Text('Edit')),
                PopupMenuItem(value: 'up', height: 36, enabled: i > 0, child: const Text('Move up')),
                PopupMenuItem(value: 'down', height: 36, enabled: i < n - 1, child: const Text('Move down')),
                const PopupMenuItem(value: 'steer', height: 36, child: Text('Send now (steer)')),
                const PopupMenuItem(value: 'remove', height: 36, child: Text('Remove')),
              ],
            ),
            IconButton(
              onPressed: () => onRemove(item),
              tooltip: 'Remove from queue',
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              padding: EdgeInsets.zero,
              icon: Icon(Icons.close_rounded, size: 18, color: scheme.onSurface.withValues(alpha: 0.55)),
            ),
            const SizedBox(width: 2),
          ],
        ),
      ),
    );
  }
}
