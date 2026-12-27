// The "add a card" panel: type a title for a new note, or pick a note that
// already exists.

import 'package:flutter/widgets.dart';

import '../../ui/database/widgets.dart' show showPanel;
import '../../ui/ui.dart';

/// What the panel returned: a new card's title, or a request to pick a note.
class KanbanAddChoice {
  const KanbanAddChoice.newCard(this.title) : existing = false;
  const KanbanAddChoice.existing() : title = '', existing = true;

  final String title;
  final bool existing;
}

Future<KanbanAddChoice?> showKanbanAddPanel(BuildContext context) =>
    showPanel<KanbanAddChoice>(
      context,
      globalRectOf(context),
      (_) => const _AddCardPanel(),
      width: 280,
    );

class _AddCardPanel extends StatefulWidget {
  const _AddCardPanel();

  @override
  State<_AddCardPanel> createState() => _AddCardPanelState();
}

class _AddCardPanelState extends State<_AddCardPanel> {
  final _title = TextEditingController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _title.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _create(String value) {
    // An empty title makes no note; the panel stays open for a title.
    final title = value.trim();
    if (title.isEmpty) return;
    Navigator.of(context).pop(KanbanAddChoice.newCard(title));
  }

  @override
  Widget build(BuildContext context) {
    return Actions(
      actions: {
        _AddExistingNoteIntent: IntentAction<_AddExistingNoteIntent>(
          (_, ctx) => Navigator.of(ctx).pop(const KanbanAddChoice.existing()),
        ),
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.xxs, Space.xxs, Space.xxs, Space.xxs),
            child: Field(
              fieldKey: const ValueKey('kanban-card-title'),
              controller: _title,
              focusNode: _focus,
              placeholder: 'New card title',
              autofocus: true,
              onSubmitted: _create,
            ),
          ),
          const MenuItem(
            key: ValueKey('kanban-add-existing'),
            label: 'Add existing note…',
            intent: _AddExistingNoteIntent(),
          ),
        ],
      ),
    );
  }
}

class _AddExistingNoteIntent extends Intent {
  const _AddExistingNoteIntent();
}
