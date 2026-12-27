// The kanban's widgets: the full page (title, then the board) and the compact
// board an embed draws. Both use the kit's BoardRenderer.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../core/models.dart';
import '../../registry/note_type_registry.dart';
import '../../state/app_state.dart';
import '../../state/pages_store.dart';
import '../../ui/board/board_renderer.dart';
import '../../ui/board/board_source.dart';
import '../../services/addon_services.dart' show AddonServices;
import '../../ui/database/widgets.dart' show showPanel;
import '../../ui/toast.dart' show showToast;
import '../../ui/ui.dart';
import 'card_panel.dart';
import 'keyboard_menu.dart';
import 'runner_backend.dart';
import 'runner_chip.dart';
import 'runner_fake.dart';
import 'runner_picker.dart';
import 'runner_real.dart';
import 'source.dart';

/// A kanban board. [inline] is the compact embed; otherwise the board fills
/// its parent's height. [gutter] is the side space of a full-page board.
class KanbanBoard extends StatefulWidget {
  const KanbanBoard({
    super.key,
    required this.pageId,
    this.inline = false,
    this.gutter = 0,
    this.noteTypes,
  });
  final String pageId;
  final bool inline;
  final double gutter;

  /// Draws each card through its note type. The app's registry by default.
  final NoteTypeRegistry? noteTypes;

  @override
  State<KanbanBoard> createState() => _KanbanBoardState();
}

class _KanbanBoardState extends State<KanbanBoard> {
  late KanbanBoardSource _source;

  /// The card whose panel is open beside the board (desktop), and the node
  /// that had focus before, which gets it back when the panel closes.
  BoardCard? _open;

  /// Keeps the board's state when the panel opens beside it.
  final _boardKey = GlobalKey();
  FocusNode? _restoreFocus;
  final _boardFocus = BoardFocusHandle();

  @override
  void initState() {
    super.initState();
    _source = KanbanBoardSource(AppScope.of(context), widget.pageId);
  }

  @override
  void didUpdateWidget(KanbanBoard old) {
    super.didUpdateWidget(old);
    if (old.pageId != widget.pageId) {
      _source.dispose();
      _source = KanbanBoardSource(AppScope.of(context), widget.pageId);
    }
  }

  @override
  void dispose() {
    _source.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _source.colors = context.colors;
    _source.cardOpener = widget.inline ? null : _showCard;
    // With the panel docked beside it, the board gives up its wide gutters
    // and keeps scrolling sideways in the space left.
    final open = _open;
    final docked =
        open != null &&
        !widget.inline &&
        !context.sizeClass.isCompact &&
        _columnOf(open.id) != null;
    final board = ListenableBuilder(
      listenable: widget.noteTypes ?? noteTypeRegistry,
      builder: (context, _) => BoardRenderer(
        source: _source,
        inline: widget.inline,
        gutter: widget.inline ? 0 : (docked ? math.min(widget.gutter, 24) : widget.gutter),
        addCardLabel: 'New card',
        cardBuilder: _card,
        focusHandle: _boardFocus,
        cardLabel: (card) =>
            card.title.trim().isEmpty ? 'Untitled' : card.title,
        onCardMenu: (context, column, card, anchor, focus) =>
            _cardMenu(context, column, card, anchor, focus),
      ),
    );
    final keyed = KeyedSubtree(key: _boardKey, child: board);
    final content = ListenableBuilder(
      listenable: _source,
      builder: (context, _) {
        final open = _open;
        if (open == null || widget.inline || context.sizeClass.isCompact) return keyed;
        final column = _columnOf(open.id);
        if (column == null) return keyed;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: keyed),
            _sidePanel(context, open, column),
          ],
        );
      },
    );
    // Without a scope above, the board uses the agent's runners. The
    // SEED_DEMO build uses the fake runners instead.
    if (RunnerScope.maybeOf(context) != null) return content;
    final assignments = runnerSeedDemo
        ? demoRunnerAssignments
        : aiRunnerAssignments(AddonServices().aiTasks(context));
    return RunnerScope(assignments: assignments, child: content);
  }

  /// Accepts the run's result. The task layer moves the card to the board's
  /// last column; the board reloads from the change feed.
  Future<void> _accept(
    BuildContext context,
    BoardCard card,
    RunnerAssignments runners,
  ) async {
    try {
      await runners.accept(card.id);
    } on RunnerUnavailable catch (e) {
      if (context.mounted) showToast(context, e.reason);
    }
  }

  Future<void> _runCall(BuildContext context, Future<void> call) async {
    try {
      await call;
    } on RunnerUnavailable catch (e) {
      if (context.mounted) showToast(context, e.reason);
    }
  }

  /// The column that holds [cardId], or null when no loaded column does.
  BoardColumn? _columnOf(String cardId) {
    for (final column in _source.columns) {
      if (_source.loadedCards(column.id).any((card) => card.id == cardId)) {
        return column;
      }
    }
    return null;
  }

  /// Opening a card shows its panel: beside the board on desktop, a bottom
  /// sheet on a phone. An embedded board has none and opens the note.
  void _showCard(BuildContext context, BoardCard card) {
    if (context.sizeClass.isCompact) {
      showSheet<void>(
        context,
        (sheet) => SheetSurface(
          children: [_panel(sheet, card, sheet: true)],
        ),
      );
      return;
    }
    setState(() {
      _open = card;
      // A click does not focus the card, so the card is named, not read from
      // the focus: Esc or Close then returns to it whichever way it opened.
      _restoreFocus =
          _boardFocus.cardNode(card.id) ?? FocusManager.instance.primaryFocus;
    });
  }

  void _closePanel() {
    final restore = _restoreFocus;
    setState(() {
      _open = null;
      _restoreFocus = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (restore != null && restore.context != null) restore.requestFocus();
    });
  }

  Widget _sidePanel(BuildContext context, BoardCard card, BoardColumn column) {
    final c = context.colors;
    return Container(
      key: const ValueKey('kanban-card-panel'),
      width: Widths.dialog,
      decoration: BoxDecoration(
        color: c.bgPrimary,
        border: Border(left: BorderSide(color: c.border)),
      ),
      child: SingleChildScrollView(child: _panel(context, card)),
    );
  }

  /// The panel for [card]. Closing it, or going on to the note, ends it; a
  /// sheet pops itself.
  Widget _panel(BuildContext context, BoardCard card, {bool sheet = false}) {
    final meta = context.watch<PagesStore>().meta(card.id);
    final title = displayTitle(
      meta?.title ?? card.title,
      firstLine: _source.firstLineOf(card.id),
    );
    void close() {
      if (sheet) {
        Navigator.of(context).pop();
      } else {
        _closePanel();
      }
    }

    final runners = RunnerScope.maybeOf(context);
    return KanbanCardPanel(
      cardId: card.id,
      title: title,
      status: _columnOf(card.id)?.title ?? '',
      firstLine: meta?.title.trim().isNotEmpty ?? false
          ? _source.firstLineOf(card.id)
          : '',
      runners: runners,
      sheet: sheet,
      onClose: close,
      onOpenNote: () {
        close();
        _source.openNote(this.context, card);
      },
      onAssign: (anchor) {
        if (runners != null) _assignCard(context, anchor, card, runners);
      },
      onStatus: (anchor) => _statusMenu(context, anchor, card),
      onAccept: runners == null ? null : () => _accept(context, card, runners),
      onMarkFailed: runners == null
          ? null
          : () => _runCall(context, runners.markFailed(card.id)),
      onAddStep: runners == null
          ? null
          : (text) => _runCall(context, runners.addStep(card.id, text)),
      onReply: runners == null
          ? null
          : (text) => _runCall(context, runners.reply(card.id, text)),
      onOpenSession: runners == null
          ? null
          : () {
              final session = runners.sessionOf(card.id);
              if (session == null) return;
              close();
              unawaited(
                const AddonServices().openAgentSession(this.context, session),
              );
            },
    );
  }

  /// A card draws its note through the board builder, or its card builder.
  /// A type that is not installed, or a page without one, falls back to its
  /// title and first line.
  Widget _card(
    BuildContext context,
    BoardColumn column,
    BoardCard card,
    bool lifted,
  ) {
    final source = _source;
    final meta = context.watch<PagesStore>().meta(card.id);
    final pageType = meta?.pageType ?? documentType;
    final title = meta?.title ?? card.title;
    final args = NoteArgs(
      pageId: card.id,
      pageType: pageType,
      title: title,
      icon: meta?.icon,
      onOpen: () => source.openCard(context, card),
    );
    final type = (widget.noteTypes ?? noteTypeRegistry).forPage(args);
    final body = type == null
        ? _fallback(context, title, source.firstLineOf(card.id))
        : (type.boardCard ?? type.card)(context, args);
    final runners = RunnerScope.maybeOf(context);
    final shell = _CardShell(
      key: ValueKey('kanban-card-${card.id}'),
      lifted: lifted,
      menuKey: ValueKey('kanban-card-menu-${card.id}'),
      onMenu: (anchor, restoreFocus) =>
          _cardMenu(context, column, card, anchor, restoreFocus),
      // The card's semantics node (the board's focus stop) is named by its
      // title, so the note body's own text is left out of it.
      body: runners == null
          ? ExcludeSemantics(child: body)
          : _withChip(ExcludeSemantics(child: body), runners, card.id),
    );
    return lifted ? ExcludeFocus(child: shell) : shell;
  }

  /// The card's body, with its runner chip under it once the card has an
  /// assignment. The chip listens to the assignments, so it redraws alone.
  Widget _withChip(Widget body, RunnerAssignments runners, String cardId) =>
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          body,
          ListenableBuilder(
            listenable: runners,
            builder: (context, _) {
              final assignment = runners.of(cardId);
              if (assignment == null) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.fromLTRB(Space.md, 0, Space.md, Space.sm),
                child: Semantics(
                  container: true,
                  child: RunnerChip(assignment: assignment),
                ),
              );
            },
          ),
        ],
      );

  /// The title, then the first body line when the note has a title too (a
  /// note without one already shows its first line as its title).
  Widget _fallback(BuildContext context, String title, String firstLine) {
    final c = context.colors;
    final mobile = context.touch;
    final showLine = title.trim().isNotEmpty && firstLine.trim().isNotEmpty;
    return Padding(
      padding: EdgeInsets.fromLTRB(Space.md, mobile ? Space.md : Space.sm, Space.md, mobile ? Space.md : Space.sm),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            displayTitle(title, firstLine: firstLine),
            style: ts(
              context.type.ui,
              c.textPrimary,
            ),
          ),
          if (showLine)
            Text(
              firstLine.trim(),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: ts(context.type.ui, c.textSecondary, weight: Weight.regular),
            ),
        ],
      ),
    );
  }

  /// The card's menu, from its button or a right-click. Removing only drops
  /// the reference; the note stays. A phone also moves the card to another
  /// column, where it is appended; desktop moves by dragging. [anchor] is the
  /// card's menu button. The menu takes keyboard focus on its first item;
  /// Esc closes it and gives focus back to [restoreFocus].
  void _cardMenu(
    BuildContext context,
    BoardColumn column,
    BoardCard card,
    Rect anchor,
    FocusNode? restoreFocus,
  ) {
    final source = _source;
    final phone = context.touch;
    final runners = RunnerScope.maybeOf(context);
    final others = [
      for (final other in source.columns)
        if (other.id != column.id) other,
    ];
    showPanel<void>(
      context,
      anchor,
      (panel) => KeyboardMenu(
        restoreFocus: restoreFocus,
        child: Actions(
          actions: {
            _OpenCardNoteIntent: IntentAction<_OpenCardNoteIntent>((_, ctx) {
              Navigator.of(ctx).pop();
              source.openNote(context, card);
            }),
            _AssignCardIntent: IntentAction<_AssignCardIntent>((_, ctx) {
              Navigator.of(ctx).pop();
              if (runners != null) _assignCard(context, anchor, card, runners);
            }),
            _CancelCardRunIntent: IntentAction<_CancelCardRunIntent>((_, ctx) {
              Navigator.of(ctx).pop();
              if (runners != null) _runCommand(context, runners.cancel(card.id));
            }),
            _SendCardUpdateIntent: IntentAction<_SendCardUpdateIntent>(
              (_, ctx) {
                Navigator.of(ctx).pop();
                if (runners != null) {
                  _runCommand(context, runners.sendUpdate(card.id));
                }
              },
            ),
            _OpenMoveMenuIntent: IntentAction<_OpenMoveMenuIntent>((_, ctx) {
              Navigator.of(ctx).pop();
              _moveMenu(context, column, card, others);
            }),
            _RemoveCardIntent: IntentAction<_RemoveCardIntent>((_, ctx) {
              Navigator.of(ctx).pop();
              source.removeCard(column.id, card.id);
            }),
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const MenuItem(
                key: ValueKey('kanban-open-card'),
                label: 'Open',
                intent: _OpenCardNoteIntent(),
              ),
              if (runners != null)
                const MenuItem(
                  key: ValueKey('kanban-assign-card'),
                  label: 'Assign to Agent',
                  icon: Ico.sendHorizontal,
                  intent: _AssignCardIntent(),
                ),
              if (runners != null &&
                  runners.of(card.id)?.state == AssignState.running)
                const MenuItem(
                  key: ValueKey('kanban-cancel-run'),
                  label: 'Cancel run',
                  intent: _CancelCardRunIntent(),
                ),
              if (runners != null && (runners.of(card.id)?.outdated ?? false))
                const MenuItem(
                  key: ValueKey('kanban-send-update'),
                  label: 'Send note update to agent',
                  intent: _SendCardUpdateIntent(),
                ),
              if (phone && others.isNotEmpty)
                const MenuItem(
                  key: ValueKey('kanban-move-card'),
                  label: 'Move to column…',
                  intent: _OpenMoveMenuIntent(),
                ),
              const MenuItem(
                key: ValueKey('kanban-remove-card'),
                label: 'Remove from board',
                danger: true,
                intent: _RemoveCardIntent(),
              ),
            ],
          ),
        ),
      ),
      width: 220,
    );
  }

  /// Runs a command on the card's run and shows why it failed.
  Future<void> _runCommand(BuildContext context, Future<void> command) async {
    try {
      await command;
    } on RunnerUnavailable catch (e) {
      if (context.mounted) showToast(context, e.reason);
    }
  }

  /// The runner picker for [card]: a popover under its ellipsis on a wide
  /// screen, a bottom sheet under 700 px.
  Future<void> _assignCard(
    BuildContext context,
    Rect anchor,
    BoardCard card,
    RunnerAssignments runners,
  ) async {
    if (!context.mounted) return;
    await showRunnerPicker(
      context,
      anchor: anchor,
      taskId: card.id,
      assignments: runners,
    );
  }

  /// The Status choice in the card panel: every column, the card's own marked.
  /// Choosing another moves the card to the end of that column.
  void _statusMenu(BuildContext context, Rect anchor, BoardCard card) {
    final from = _columnOf(card.id);
    if (from == null) return;
    final source = _source;
    showPanel<void>(
      context,
      anchor,
      (panel) => KeyboardMenu(
        child: Actions(
          actions: {
            _MoveCardToColumnIntent: IntentAction<_MoveCardToColumnIntent>(
              (intent, ctx) {
                Navigator.of(ctx).pop();
                if (intent.columnId != from.id) {
                  source.moveCardToEnd(card.id, from.id, intent.columnId);
                }
              },
            ),
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final target in source.columns)
                MenuItem(
                  key: ValueKey('kanban-status-choice-${target.id}'),
                  label: target.title,
                  selected: target.id == from.id,
                  intent: _MoveCardToColumnIntent(target.id),
                ),
            ],
          ),
        ),
      ),
      width: 220,
    );
  }

  /// The phone's column list for Move to column…. Choosing one appends the
  /// card to the end of that column.
  void _moveMenu(
    BuildContext anchor,
    BoardColumn from,
    BoardCard card,
    List<BoardColumn> targets,
  ) {
    if (!anchor.mounted) return;
    final source = _source;
    showPanel<void>(
      anchor,
      globalRectOf(anchor),
      (panel) => Actions(
        actions: {
          _MoveCardToColumnIntent: IntentAction<_MoveCardToColumnIntent>(
            (intent, ctx) {
              Navigator.of(ctx).pop();
              source.moveCardToEnd(card.id, from.id, intent.columnId);
            },
          ),
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final target in targets)
              MenuItem(
                key: ValueKey('kanban-move-target-${target.id}'),
                label: target.title,
                intent: _MoveCardToColumnIntent(target.id),
              ),
          ],
        ),
      ),
      width: 220,
    );
  }
}

/// A card's box: its note body, with the card menu button in its own column
/// at the top right, so the button never covers the note's text. On desktop
/// the button shows while the pointer is over the card or the card has
/// keyboard focus; on a phone it is always shown. The space is kept either
/// way, so the body does not shift.
///
/// The board gives each card one keyboard stop. The context-menu key and
/// Shift+F10 on it open the card menu (see `KanbanBoard.onCardMenu`); the
/// button itself is for the pointer and for touch.
class _CardShell extends StatefulWidget {
  const _CardShell({
    super.key,
    required this.lifted,
    required this.menuKey,
    required this.onMenu,
    required this.body,
  });
  final bool lifted;
  final Key menuKey;

  /// Opens the menu under [anchor] (the menu button); the second argument is
  /// the node that gets focus back when the menu is closed with Esc.
  final void Function(Rect anchor, FocusNode? restoreFocus) onMenu;
  final Widget body;

  @override
  State<_CardShell> createState() => _CardShellState();
}

class _CardShellState extends State<_CardShell> {
  bool _hovered = false;
  final _buttonKey = GlobalKey();

  void _openMenu() {
    final box = _buttonKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    widget.onMenu(
      box.localToGlobal(Offset.zero) & box.size,
      BoardCardFocus.maybeOf(context)?.node,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final phone = context.touch;
    final focused = BoardCardFocus.maybeOf(context)?.focused ?? false;
    final shown = phone || _hovered || focused;
    final content = widget.lifted
        ? widget.body
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: widget.body),
              Padding(
                padding: EdgeInsets.only(top: phone ? Space.hair : Space.xxs, right: Space.xxs),
                child: ExcludeFocus(
                  excluding: !shown,
                  child: Opacity(
                    key: _buttonKey,
                    opacity: shown ? 1 : 0,
                    child: IgnorePointer(
                      ignoring: !shown,
                      // Its own semantics node, apart from the card's.
                      child: Semantics(
                        container: true,
                        child: Actions(
                          actions: {
                            _OpenCardMenuIntent:
                                IntentAction<_OpenCardMenuIntent>(
                                  (_, _) => _openMenu(),
                                ),
                          },
                          child: Button.icon(
                            Ico.more,
                            key: widget.menuKey,
                            size: phone ? ControlSize.xl : ControlSize.sm,
                            glyph: IconSize.lg,
                            color: c.iconTertiary,
                            semanticLabel: 'Card menu',
                            intent: const _OpenCardMenuIntent(),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
    final box = MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: DecoratedBox(
        decoration: BlockDecoration(
          color: c.bgPrimary,
          borderRadius: Radii.panel,
          border: Border.all(color: c.border),
          boxShadow: widget.lifted ? c.shadowHover : c.shadow,
        ),
        child: content,
      ),
    );
    if (widget.lifted) return box;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      // A tap recogniser adds a tap action to semantics even for a secondary
      // tap; the board's card node already has the tap and the menu button.
      excludeFromSemantics: true,
      onSecondaryTapUp: (_) => _openMenu(),
      child: box,
    );
  }
}

/// The full-page kanban: the note's title, then the board, on the desk
/// background. The gutters are the database page's.
class KanbanPage extends StatelessWidget {
  const KanbanPage({
    super.key,
    required this.pageId,
    this.title = '',
    this.titleController,
    this.onTitleChanged,
    this.noteTypes,
  });
  final String pageId;
  final String title;
  final TextEditingController? titleController;
  final ValueChanged<String>? onTitleChanged;
  final NoteTypeRegistry? noteTypes;

  @override
  Widget build(BuildContext context) {
    final mobile = context.sizeClass.isCompact;
    return ColoredBox(
      color: context.colors.desk,
      child: LayoutBuilder(
        builder: (context, box) {
          final gutter = mobile
              ? Layout.gutter
              : (box.maxWidth >= PageChrome.wideAt ? PageChrome.fullWidthMargin : PageChrome.columnMargin);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  mobile ? Space.lg : Space.md,
                  gutter,
                  0,
                ),
                child: _KanbanTitle(
                  title: title,
                  controller: titleController,
                  onChanged: onTitleChanged,
                ),
              ),
              const Gap(Space.md),
              Expanded(
                child: KanbanBoard(
                  pageId: pageId,
                  gutter: gutter,
                  noteTypes: noteTypes,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _KanbanTitle extends StatefulWidget {
  const _KanbanTitle({required this.title, this.controller, this.onChanged});
  final String title;
  final TextEditingController? controller;
  final ValueChanged<String>? onChanged;

  @override
  State<_KanbanTitle> createState() => _KanbanTitleState();
}

class _KanbanTitleState extends State<_KanbanTitle> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final style = tsDisplay(
      context.type.display,
      c.textPrimary,
    );
    final controller = widget.controller;
    if (controller == null) {
      return Text(displayTitle(widget.title), style: style);
    }
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => Stack(
        children: [
          if (controller.text.isEmpty)
            Positioned.fill(
              child: IgnorePointer(
                child: Text(
                  'Untitled',
                  maxLines: 1,
                  style: style.copyWith(color: c.textTertiary),
                ),
              ),
            ),
          SelectionToolbarHost(builder: (context, onSelectionChanged, showHandles) => EditableText(
            key: const ValueKey('kanban-title'),
            controller: controller,
            focusNode: _focus,
            style: style,
            cursorColor: c.textPrimary,
            backgroundCursorColor: c.textTertiary,
            selectionColor: c.textSelection,
            cursorWidth: 1.5,
            maxLines: null,
            selectionControls: selectionControlsFor(context),
            contextMenuBuilder: contextMenuFor(context),
            showSelectionHandles: showHandles,
            onSelectionChanged: onSelectionChanged,
            onChanged: widget.onChanged,
          )),
        ],
      ),
    );
  }
}

class _OpenCardNoteIntent extends Intent {
  const _OpenCardNoteIntent();
}

class _AssignCardIntent extends Intent {
  const _AssignCardIntent();
}

class _CancelCardRunIntent extends Intent {
  const _CancelCardRunIntent();
}

class _SendCardUpdateIntent extends Intent {
  const _SendCardUpdateIntent();
}

class _OpenMoveMenuIntent extends Intent {
  const _OpenMoveMenuIntent();
}

class _RemoveCardIntent extends Intent {
  const _RemoveCardIntent();
}

class _MoveCardToColumnIntent extends ValueIntent {
  const _MoveCardToColumnIntent(this.columnId);
  final String columnId;

  @override
  List<Object?> get props => [columnId];
}

class _OpenCardMenuIntent extends Intent {
  const _OpenCardMenuIntent();
}
