import 'navigation.dart';

import 'package:agent_kit_core/agent_kit_core.dart'
    as kit
    show
        ActivityGroup,
        AssistantMessage,
        NoticeLine,
        NoticeTone,
        ToolRow,
        WorkState;
import 'package:agent_kit/agent_kit.dart'
    as kit
    show
        ActivityGroupView,
        AssistantProse,
        FileEditRow,
        NoticeLineView,
        UndoRefused;
import 'package:flutter/widgets.dart';

import '../../state/app_state.dart';
import '../../state/pages_store.dart';
import '../../ui/ui.dart';
import 'agent_cells.dart';
import 'agent_markdown.dart';
import 'agent_store.dart';
import 'agent_transcript.dart';
import 'kit_backend.dart' show kitFileEdit, kitToolKind;

class AgentTurnView extends StatelessWidget {
  const AgentTurnView({super.key, required this.turn, required this.store});
  final AgentTurn turn;
  final AgentStore store;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final text in turn.texts)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.md),
            child: KeyedSubtree(
              key: ValueKey('agent-msg-${text.id}'),
              child: kit.AssistantProse(
                kit.AssistantMessage(id: text.id, markdown: text.text),
                renderer: const ScratchMarkdownRenderer(),
              ),
            ),
          ),
        if (turn.streaming.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.md),
            child: KeyedSubtree(
              key: const ValueKey('agent-msg-live'),
              child: kit.AssistantProse(
                kit.AssistantMessage(
                  id: '${turn.id}-live',
                  markdown: turn.streaming,
                  streaming: true,
                ),
                renderer: const ScratchMarkdownRenderer(),
              ),
            ),
          ),
        for (final edit in turn.edits)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.xs),
            child: AgentEditRow(
              key: ValueKey('agent-edit-row-${edit.id}'),
              edit: edit,
              sessionId: store.openId,
              onUndo: () => store.undoEdit(edit.id),
            ),
          ),
        if (turn.activity.isNotEmpty || turn.cells.isNotEmpty)
          AgentWorkRow(key: ValueKey('agent-work-${turn.id}'), turn: turn),
        if (turn.live)
          Padding(
            padding: const EdgeInsets.only(top: Space.sm),
            child: Row(
              children: [
                Spinner(size: IconSize.xs, color: c.iconTertiary),
                const Gap(Space.sm),
                Expanded(
                  child: Text(
                    'Working${(store.latestActivitySummary ?? turn.activity.lastOrNull?.summary ?? '').isEmpty ? '' : ' · ${store.latestActivitySummary ?? turn.activity.last.summary}'}',
                    key: const ValueKey('agent-working'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: ts(context.type.uiSmall, c.textTertiary),
                  ),
                ),
              ],
            ),
          ),
        if (turn.run?.status == 'cancelled')
          Padding(
            padding: const EdgeInsets.only(top: Space.sm),
            child: kit.NoticeLineView(
              kit.NoticeLine(id: '${turn.id}-stopped', text: 'Stopped.'),
            ),
          ),
        if ((turn.run?.error ?? '').isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: Space.sm),
            child: kit.NoticeLineView(
              kit.NoticeLine(
                id: '${turn.id}-error',
                text: turn.run!.error!,
                tone: kit.NoticeTone.danger,
              ),
            ),
          ),
      ],
    );
  }
}

/// Tool names, rather than their summaries, determine stable work counts.
String workSummary(AgentTurn turn) {
  final names = turn.activity.isEmpty
      ? turn.cells.map((c) => c.tool)
      : turn.activity.map((a) => a.name);
  final failed = turn.activity.isEmpty
      ? turn.cells.where((c) => c.status == CellStatus.failed).length
      : turn.activity.where((a) => a.isError).length;
  return verbSummary(names, failed);
}

/// The verb line for tool [names] ("Searched 2× · Read 1 page"), with a
/// count of [failed] calls.
String verbSummary(Iterable<String> names, int failed) {
  final counts = <String, int>{};
  for (final name in names) {
    final group = switch (name) {
      'search_notes' ||
      'search' ||
      'search_pages' ||
      'search_blocks' ||
      'vault_search' => 'searched',
      'get_page' ||
      'read_page' ||
      'page_get' ||
      'read_file' ||
      'get_blocks' ||
      'query_database' ||
      'agenda' => 'read',
      'read' => 'read_files',
      'write' || 'edit' => 'edited_files',
      'list' => 'listed',
      'create_page' ||
      'edit_page' ||
      'upsert_row' ||
      'replace_page' ||
      'update_block' ||
      'delete_block' ||
      'move_blocks' ||
      'move_page' ||
      'trash_page' ||
      'delete_page' ||
      'rename_page' ||
      'update_task' ||
      'daily_note' => 'edited',
      'open_page' ||
      'highlight' ||
      'highlight_blocks' ||
      'ui_open_page' ||
      'ui_highlight' => 'opened',
      'exec' || 'shell' => 'ran',
      _ => 'other',
    };
    counts[group] = (counts[group] ?? 0) + 1;
  }
  return [
    for (final label in [
      'searched',
      'read',
      'read_files',
      'edited',
      'edited_files',
      'listed',
      'opened',
      'ran',
      'other',
    ])
      if (counts.containsKey(label))
        switch (label) {
          'searched' => 'Searched ${counts[label]}×',
          'read' =>
            'Read ${counts[label]} ${counts[label] == 1 ? 'page' : 'pages'}',
          'edited' =>
            'Edited ${counts[label]} ${counts[label] == 1 ? 'page' : 'pages'}',
          'read_files' =>
            'Read ${counts[label]} ${counts[label] == 1 ? 'file' : 'files'}',
          'edited_files' =>
            'Edited ${counts[label]} ${counts[label] == 1 ? 'file' : 'files'}',
          'listed' => 'Listed ${counts[label]}×',
          'opened' =>
            'Opened ${counts[label]} ${counts[label] == 1 ? 'page' : 'pages'}',
          'ran' =>
            'Ran ${counts[label]} ${counts[label] == 1 ? 'command' : 'commands'}',
          _ =>
            '${counts[label]} ${counts[label] == 1 ? 'other call' : 'other calls'}',
        },
    if (failed > 0) '$failed failed',
  ].join(' · ');
}

/// A turn's tool work: the kit's activity group under Scratch's verb line,
/// with "Show code" for the turn's code cells once the group is open.
class AgentWorkRow extends StatelessWidget {
  const AgentWorkRow({super.key, required this.turn});
  final AgentTurn turn;

  kit.ActivityGroup _group() => kit.ActivityGroup(
    id: turn.id,
    rows: turn.activity.isEmpty
        ? [
            for (final cell in turn.cells)
              kit.ToolRow(
                id: cell.id,
                name: cell.tool,
                kind: kitToolKind(cell.tool),
                target: cell.firstLine,
                state: switch (cell.status) {
                  CellStatus.failed => kit.WorkState.failed,
                  _ => kit.WorkState.done,
                },
              ),
          ]
        : [
            for (final a in turn.activity)
              kit.ToolRow(
                id: '${a.callId}-${a.order}',
                name: a.name,
                kind: kitToolKind(a.name),
                target: a.summary,
                state: a.isError ? kit.WorkState.failed : kit.WorkState.done,
              ),
          ],
  );

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: Space.xs),
    child: kit.ActivityGroupView(
      _group(),
      initiallyOpen: false,
      summaryOf: (_) => workSummary(turn),
      footer: turn.cells.isNotEmpty && !turn.live
          ? CodeDisclosure(id: turn.id, cells: turn.cells)
          : null,
    ),
  );
}

/// "Show code" for a turn's code cells (the chat's old work row and the kit
/// pane's activity footer).
class CodeDisclosure extends StatefulWidget {
  const CodeDisclosure({super.key, required this.id, required this.cells});
  final String id;
  final List<CodeCell> cells;
  @override
  State<CodeDisclosure> createState() => _CodeDisclosureState();
}

class _CodeDisclosureState extends State<CodeDisclosure> {
  bool _code = false;
  @override
  Widget build(BuildContext context) => Actions(
    actions: {
      _ToggleCodeIntent: IntentAction<_ToggleCodeIntent>(
        (_, _) => setState(() => _code = !_code),
      ),
    },
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextBtn(
            _code ? 'Hide code' : 'Show code',
            key: ValueKey('agent-work-${widget.id}-code'),
            size: ControlSize.sm,
            intent: const _ToggleCodeIntent(),
          ),
        ),
        if (_code)
          for (final cell in widget.cells)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.xs),
              child: CodeCellRow(key: ValueKey('agent-${cell.id}'), cell: cell),
            ),
      ],
    ),
  );
}

class _ToggleCodeIntent extends Intent {
  const _ToggleCodeIntent();
}

/// A page edit as the kit's edit row: Scratch's wording, "Open" at the
/// changed blocks, and an undo that finishes later (the row shows
/// "Undoing…"; a refusal's reason shows under the row).
class AgentEditRow extends StatefulWidget {
  const AgentEditRow({
    super.key,
    required this.edit,
    required this.onUndo,
    this.sessionId,
  });
  final AgentEdit edit;
  final Future<AgentEdit> Function() onUndo;
  final String? sessionId;
  @override
  State<AgentEditRow> createState() => _AgentEditRowState();
}

class _AgentEditRowState extends State<AgentEditRow> {
  AgentEdit? _result;

  @override
  void didUpdateWidget(AgentEditRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.edit != widget.edit) _result = null;
  }

  Future<void> _undo() async {
    try {
      final result = await widget.onUndo();
      if (mounted) setState(() => _result = result);
    } catch (e) {
      throw kit.UndoRefused('$e'.replaceFirst(RegExp(r'^Exception: '), ''));
    }
  }

  @override
  Widget build(BuildContext context) {
    final edit = _result ?? widget.edit;
    final pages = context.watch<PagesStore>();
    final pageName = displayTitle(
      edit.pageTitle,
      firstLine: pages.meta(edit.pageId)?.firstLine ?? '',
    );
    return KeyedSubtree(
      key: ValueKey('agent-edit-${edit.id}'),
      child: kit.FileEditRow(
        kitFileEdit(
          edit,
          label: switch (edit.kind) {
            'created' => 'Created $pageName',
            'trashed' => 'Moved $pageName to trash',
            'row' => 'Updated a row in $pageName',
            _ => 'Edited $pageName',
          },
          path: pageName,
        ),
        openEveryEdit: true,
        onOpen: () => openAgentPage(
          context,
          edit.pageId,
          edit.pageTitle,
          blocks: edit.changedBlocks,
          sessionId: widget.sessionId,
        ),
        onUndo: _undo,
      ),
    );
  }
}
