// The merge proposals Triage made: each entry names the page it keeps (the
// older) and the page it merges in (the newer), the reason, and Merge /
// Dismiss. A merged entry says "Merged" and offers Undo. A full-screen page
// on a phone, a centred panel on desktop. The list is the store's; this file
// holds only the widget, so it can move into a Review view later.

import 'package:flutter/widgets.dart';

import '../../shell/navigation.dart' show openPage;
import '../../state/app_state.dart';
import '../../ui/toast.dart';
import '../../ui/ui.dart';
import 'triage_copy.dart';
import 'triage_store.dart';

/// Shows the proposals as a screen (phone) or a panel (desktop).
Future<void> showProposals(BuildContext context) {
  final store = TriageStore.of(context.app);
  final opener = context;
  Widget panel(BuildContext ctx) => ProposalsPanel(
    store: store,
    onOpenPage: (id, title) {
      Navigator.of(ctx).pop();
      if (opener.mounted) openPage(opener, id, title);
    },
  );
  if (context.sizeClass.isCompact) {
    return pushScreen<void>(
      context,
      (ctx) => ScreenScaffold(title: proposalsTitle, body: panel(ctx)),
      name: '/triage-proposals',
    );
  }
  return showModalPanel<void>(
    context,
    (ctx) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _PanelHeader(),
        Expanded(child: panel(ctx)),
      ],
    ),
    width: TriageSize.width,
    height: TriageSize.height,
  );
}

class _PanelHeader extends StatelessWidget {
  const _PanelHeader();
  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      constraints: const BoxConstraints(minHeight: TriageSize.header),
      padding: const EdgeInsets.symmetric(horizontal: Space.lg),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.borderSubtle)),
      ),
      child: Text(
        proposalsTitle,
        style: ts(context.type.ui, c.textPrimary, weight: Weight.strong),
      ),
    );
  }
}

class _UndoMergeProposalIntent extends ValueIntent {
  const _UndoMergeProposalIntent(this.id);
  final String id;

  @override
  List<Object?> get props => [id];
}

class _DismissProposalIntent extends ValueIntent {
  const _DismissProposalIntent(this.id);
  final String id;

  @override
  List<Object?> get props => [id];
}

class _MergeProposalIntent extends ValueIntent {
  const _MergeProposalIntent(this.id);
  final String id;

  @override
  List<Object?> get props => [id];
}

class _UndoTriageRunIntent extends ValueIntent {
  const _UndoTriageRunIntent(this.taskId);
  final String taskId;

  @override
  List<Object?> get props => [taskId];
}

class ProposalsPanel extends StatefulWidget {
  const ProposalsPanel({super.key, required this.store, this.onOpenPage});

  final TriageStore store;

  /// Called with a page's id and title when its title is tapped.
  final void Function(String id, String title)? onOpenPage;

  @override
  State<ProposalsPanel> createState() => _ProposalsPanelState();
}

class _ProposalsPanelState extends State<ProposalsPanel> {
  final _busy = <String>{};

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_changed);
    widget.store.load();
  }

  @override
  void dispose() {
    widget.store.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _act(
    Object target,
    String label,
    Future<void> Function(String id) call,
  ) async {
    final id = target is TriageProposalDto ? target.id : target as String;
    if (!_busy.add(id)) return;
    setState(() {});
    try {
      await call(id);
    } catch (e) {
      if (mounted) showErrorToast(context, decisionFailed(label, e));
    } finally {
      _busy.remove(id);
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final ty = context.type;
    final items = widget.store.items;
    final applied = widget.store.applied;
    if (items.isEmpty && applied.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(Space.xl),
          child: widget.store.loaded
              ? Text(
                  proposalsEmpty,
                  key: const ValueKey('proposals-empty'),
                  textAlign: TextAlign.center,
                  style: ts(ty.ui, c.textSecondary, weight: Weight.regular),
                )
              : const SizedBox.shrink(),
        ),
      );
    }
    return Actions(
      actions: {
        _UndoMergeProposalIntent: IntentAction<_UndoMergeProposalIntent>(
          (intent, _) => _act(intent.id, 'Undo', widget.store.undoMerge),
          enabled: (intent) => !_busy.contains(intent.id),
        ),
        _DismissProposalIntent: IntentAction<_DismissProposalIntent>(
          (intent, _) => _act(intent.id, 'Dismiss', widget.store.dismiss),
          enabled: (intent) => !_busy.contains(intent.id),
        ),
        _MergeProposalIntent: IntentAction<_MergeProposalIntent>(
          (intent, _) => _act(intent.id, 'Merge', widget.store.merge),
          enabled: (intent) => !_busy.contains(intent.id),
        ),
        _UndoTriageRunIntent: IntentAction<_UndoTriageRunIntent>(
          (intent, _) => _act(
            intent.taskId,
            'Undo',
            (_) => widget.store.undoRun(intent.taskId),
          ),
          enabled: (intent) => !_busy.contains(intent.taskId),
        ),
      },
      child: ListView.separated(
        key: const ValueKey('proposals-list'),
        padding: EdgeInsets.symmetric(
          horizontal: context.sizeClass.isCompact ? Layout.gutter : Space.md,
          vertical: Space.sm,
        ),
        itemCount: items.length + applied.length,
        separatorBuilder: (_, _) => const Gap(Space.sm),
        itemBuilder: (_, i) => i < items.length
            ? _entry(context, items[i])
            : _run(context, applied[i - items.length]),
      ),
    );
  }

  Widget _entry(BuildContext context, TriageProposalDto p) {
    final c = context.colors;
    final ty = context.type;
    final merged = p.status == TriageStatus.accepted;
    final keep = displayTitle(p.keepTitle);
    final dropped = displayTitle(p.droppedTitle);
    final small = ts(ty.uiSmall, c.textTertiary, weight: Weight.regular);
    final h = context.metrics.control;
    return Container(
      key: ValueKey('proposal-${p.id}'),
      padding: const EdgeInsets.all(Space.md),
      decoration: BlockDecoration(
        color: c.bgSecondary,
        borderRadius: Radii.ctl,
        border: Border.all(color: c.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _titleLine(context, 'Keeps', p.keepId, keep, 'proposal-keep-${p.id}'),
          const Gap(Space.xxs),
          _titleLine(
            context,
            'Merges in',
            p.droppedId,
            dropped,
            'proposal-drop-${p.id}',
          ),
          const Gap(Space.sm),
          Text(
            p.reason,
            key: ValueKey('proposal-reason-${p.id}'),
            style: ts(ty.ui, c.textPrimary, weight: Weight.regular),
          ),
          const Gap(Space.xs),
          Text(
            merged ? mergedNote(dropped) : mergeConsequence(keep, dropped),
            style: small,
          ),
          const Gap(Space.md),
          Row(
            children: [
              if (merged) ...[
                Container(
                  key: ValueKey('proposal-merged-${p.id}'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: Space.sm,
                    vertical: Space.hair,
                  ),
                  decoration: BlockDecoration(
                    color: c.okBg,
                    borderRadius: Radii.pill,
                  ),
                  child: Text(
                    'Merged',
                    style: ts(ty.uiSmall, c.textPrimary, weight: Weight.strong),
                  ),
                ),
                const Spacer(),
                Button.secondary(
                  key: ValueKey('proposal-undo-${p.id}'),
                  label: 'Undo',
                  size: h,
                  intent: _UndoMergeProposalIntent(p.id),
                ),
              ] else ...[
                const Spacer(),
                Button.secondary(
                  key: ValueKey('proposal-dismiss-${p.id}'),
                  label: 'Dismiss',
                  size: h,
                  intent: _DismissProposalIntent(p.id),
                ),
                const Gap(Space.sm),
                Button.primary(
                  key: ValueKey('proposal-merge-${p.id}'),
                  label: 'Merge',
                  size: h,
                  intent: _MergeProposalIntent(p.id),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _run(BuildContext context, TriageRunDto run) {
    final c = context.colors;
    final ty = context.type;
    final h = context.metrics.control;
    return Container(
      key: ValueKey('applied-${run.task}'),
      padding: const EdgeInsets.all(Space.md),
      decoration: BlockDecoration(
        color: c.bgSecondary,
        borderRadius: Radii.ctl,
        border: Border.all(color: c.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            appliedTitle,
            style: ts(ty.ui, c.textPrimary, weight: Weight.strong),
          ),
          const Gap(Space.xs),
          for (final a in run.actions)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.xxs),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onOpenPage == null
                    ? null
                    : () => widget.onOpenPage!(
                        a.pageId,
                        displayTitle(a.pageTitle),
                      ),
                child: Text(
                  a.kind == 'link'
                      ? appliedLink(
                          displayTitle(a.pageTitle),
                          displayTitle(a.targetTitle),
                        )
                      : appliedTag(displayTitle(a.pageTitle), a.target),
                  style: ts(ty.ui, c.accentInk, weight: Weight.regular),
                ),
              ),
            ),
          const Gap(Space.hair),
          Text(
            appliedUndoNote,
            style: ts(ty.uiSmall, c.textTertiary, weight: Weight.regular),
          ),
          const Gap(Space.md),
          Row(
            children: [
              const Spacer(),
              Button.secondary(
                key: ValueKey('applied-undo-${run.task}'),
                label: 'Undo',
                size: h,
                intent: _UndoTriageRunIntent(run.task),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _titleLine(
    BuildContext context,
    String role,
    String id,
    String title,
    String key,
  ) {
    final c = context.colors;
    final ty = context.type;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        SizedBox(
          width: TriageSize.label,
          child: Text(role, style: ts(ty.uiSmall, c.textTertiary, weight: Weight.regular)),
        ),
        Expanded(
          child: GestureDetector(
            key: ValueKey(key),
            behavior: HitTestBehavior.opaque,
            onTap: widget.onOpenPage == null
                ? null
                : () => widget.onOpenPage!(id, title),
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: ts(ty.ui, c.accentInk, weight: Weight.strong),
            ),
          ),
        ),
      ],
    );
  }
}
