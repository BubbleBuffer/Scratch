// The "Send feedback" sheet: a text field for what happened, the screenshot
// (removable) and the diagnostics that will be sent, collapsed by default.
// On a phone it is a bottom sheet, on desktop a dialog. It pops with true
// once [onSend] has saved the report.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../ui/ui.dart';

class FeedbackSheet extends StatefulWidget {
  const FeedbackSheet({
    super.key,
    required this.screenshot,
    required this.diagnostics,
    required this.onSend,
  });

  /// The PNG to attach, or null when there is none.
  final Uint8List? screenshot;

  /// The text that will be sent after the typed words: already redacted.
  final String diagnostics;

  /// Saves the report. Completes with true when it was saved.
  final Future<bool> Function(String text, Uint8List? screenshot) onSend;

  @override
  State<FeedbackSheet> createState() => _FeedbackSheetState();
}

class _FeedbackSheetState extends State<FeedbackSheet> {
  final _text = TextEditingController();
  late Uint8List? _screenshot = widget.screenshot;
  bool _detailsOpen = false;
  bool _sending = false;

  /// The phone sheet height outside its scrolling middle: the top and bottom
  /// padding, the handle, the title, the gaps and the buttons. Measured on the
  /// 375x812 shots; the bottom safe-area inset is taken off at build time.
  static const _phoneChrome = FeedbackForm.sheetChrome;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_sending) return;
    setState(() => _sending = true);
    final saved = await widget.onSend(_text.text, _screenshot);
    if (!mounted) return;
    if (saved) {
      Navigator.of(context).pop(true);
    } else {
      // The text and the screenshot stay as they were, for another try.
      setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final ty = context.type;
    // A sheet on a compact screen, a panel otherwise.
    final mobile = context.sizeClass.isCompact;
    final title = Text(
      'Send feedback',
      style: tsDisplay(context.type.h3, c.textPrimary, weight: Weight.display),
    );
    // The part that scrolls: the text, the screenshot and the diagnostics.
    final scrolling = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Field(
          fieldKey: const ValueKey('feedback-text'),
          controller: _text,
          placeholder: 'What happened?',
          minLines: FeedbackForm.lines,
          maxLines: FeedbackForm.maxLines,
          autofocus: !context.touch,
        ),
        if (_screenshot case final shot?) ...[
          const Gap(Space.md),
          _thumbnail(context, shot, maxHeight: mobile ? FeedbackForm.shotCompact : FeedbackForm.shot),
        ],
        const Gap(Space.sm),
        Hover(
          key: const ValueKey('feedback-diagnostics-toggle'),
          onTap: () => setState(() => _detailsOpen = !_detailsOpen),
          borderRadius: Radii.ctl,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: ControlSize.md.height),
            child: Row(
              children: [
                Icon20(
                  _detailsOpen ? Ico.chevronDown : Ico.chevronRight,
                  size: IconSize.sm,
                  color: c.iconTertiary,
                ),
                const Gap(Space.xs),
                Text('Diagnostics', style: ts(ty.uiSmall, c.textSecondary)),
              ],
            ),
          ),
        ),
        if (_detailsOpen)
          Container(
            key: const ValueKey('feedback-diagnostics'),
            constraints: const BoxConstraints(maxHeight: FeedbackForm.diagnostics),
            width: double.infinity,
            padding: const EdgeInsets.all(Space.md),
            decoration: BlockDecoration(
              color: c.bgSecondary,
              borderRadius: Radii.ctl,
            ),
            child: SingleChildScrollView(
              child: Text(
                widget.diagnostics,
                style: ts(ty.uiSmall, c.textSecondary, mono: true),
              ),
            ),
          ),
      ],
    );
    // Cancel and Send stay at the bottom, outside the scrolling part.
    final buttons = Actions(
      actions: {
        _SendFeedbackIntent: IntentAction<_SendFeedbackIntent>((_, _) => _send()),
      },
      child: const Row(
        children: [
          Expanded(
            child: Button.secondary(
              key: ValueKey('feedback-cancel'),
              label: 'Cancel',
              expand: true,
              intent: DismissIntent(),
            ),
          ),
          Gap(Space.sm),
          Expanded(
            child: Button.primary(
              key: ValueKey('feedback-send'),
              label: 'Send',
              expand: true,
              intent: _SendFeedbackIntent(),
            ),
          ),
        ],
      ),
    );
    if (mobile) {
      // SheetSurface scrolls its children as one column, so the middle is
      // capped to the room the sheet has: the title and buttons stay in view.
      final media = MediaQuery.of(context);
      final room =
          media.size.height * Layout.sheetHeight - _phoneChrome - media.padding.bottom;
      return SheetSurface(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Layout.gutter),
            child: title,
          ),
          const Gap(Space.md),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Layout.gutter),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: room),
              child: SingleChildScrollView(child: scrolling),
            ),
          ),
          const Gap(Space.lg),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              Layout.gutter,
              0,
              Layout.gutter,
              Space.sm,
            ),
            child: buttons,
          ),
        ],
      );
    }
    // The dialog height is capped by its panel, so only the middle scrolls.
    return Padding(
      padding: const EdgeInsets.all(Space.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          title,
          const Gap(Space.md),
          Flexible(child: SingleChildScrollView(child: scrolling)),
          const Gap(Space.lg),
          buttons,
        ],
      ),
    );
  }

  /// The screenshot at its own proportions, at most [maxHeight] tall, with a
  /// 1px border and the remove button in its top-right corner.
  Widget _thumbnail(
    BuildContext context,
    Uint8List shot, {
    required double maxHeight,
  }) {
    final c = context.colors;
    return Align(
      alignment: Alignment.centerLeft,
      child: Stack(
        children: [
          Container(
            padding: const EdgeInsets.all(Space.hair),
            decoration: BlockDecoration(
              border: Border.all(color: c.border),
              borderRadius: Radii.ctl,
            ),
            child: BlockClip(
              borderRadius: Radii.ctl,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxHeight),
                child: Image.memory(
                  shot,
                  key: const ValueKey('feedback-screenshot'),
                  fit: BoxFit.contain,
                ),
              ),
            ),
          ),
          Positioned(
            top: Space.xxs,
            right: Space.xxs,
            child: DecoratedBox(
              decoration: BlockDecoration(color: c.bgPrimary, borderRadius: Radii.ctl),
              child: Button.icon(
                Ico.close,
                key: const ValueKey('feedback-remove-screenshot'),
                semanticLabel: 'Remove screenshot',
                intent: Run(() => setState(() => _screenshot = null)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SendFeedbackIntent extends Intent {
  const _SendFeedbackIntent();
}
