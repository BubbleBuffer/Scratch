// The "Marked done" message with Undo. Same structure as the calendar drop
// toast in the tasks add-on; that file is not exported, so the pattern is
// repeated here rather than imported.

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../ui/ui.dart';

/// Shows [message] over the bottom of the screen, above the phone's footer.
/// Returns an idempotent dismiss callback.
VoidCallback showQueryToast(
  BuildContext context,
  String message, {
  Future<void> Function()? undo,
  void Function(Object error)? onError,
  VoidCallback? onDismissed,
}) {
  late final OverlayEntry entry;
  Timer? timer;
  var dismissed = false;
  void dismiss() {
    if (dismissed) return;
    dismissed = true;
    timer?.cancel();
    entry.remove();
    onDismissed?.call();
  }

  entry = OverlayEntry(
    builder: (ctx) => Positioned(
      left: Space.xl,
      right: Space.xl,
      bottom: MediaQuery.viewInsetsOf(ctx).bottom + ToastPlacement.bottom,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Actions(
          actions: {
            _UndoQueryToastIntent: IntentAction<_UndoQueryToastIntent>(
              (_, _) async {
                dismiss();
                if (undo == null) return;
                try {
                  await undo();
                } catch (error) {
                  onError?.call(error);
                }
              },
            ),
          },
          child: MenuSurface(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.lg, vertical: Space.md),
              child: Row(
                key: const ValueKey('query-toast'),
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      message,
                      style: ts(ctx.type.ui, ctx.colors.textPrimary),
                    ),
                  ),
                  if (undo != null) ...[
                    const Gap(Space.lg),
                    const Button.quiet(
                      label: 'Undo',
                      key: ValueKey('query-toast-undo'),
                      intent: _UndoQueryToastIntent(),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  Overlay.of(context).insert(entry);
  timer = Timer(const Duration(seconds: 6), dismiss);
  return dismiss;
}

class _UndoQueryToastIntent extends Intent {
  const _UndoQueryToastIntent();
}
