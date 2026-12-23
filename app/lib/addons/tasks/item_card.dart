import 'package:flutter/widgets.dart';

import '../../core/models.dart';
import '../../state/agenda_store.dart' show months;
import '../../ui/database/db_icons.dart';
import '../../ui/ui.dart';

/// The same small source-aware row in Today, Calendar, note cards and embeds.
class ShortItemCard extends StatelessWidget {
  const ShortItemCard({
    super.key,
    required this.item,
    this.calendars,
    this.sourceTitle,
    this.overdue = false,
    this.showDate = false,
    this.onOpen,
    this.onToggle,
    this.busy = false,
    this.checkbox = true,
    this.undated = false,
  });
  final AgendaItem item;
  final CalendarSettings? calendars;
  final String? sourceTitle;
  final bool overdue, showDate, busy, checkbox, undated;
  final VoidCallback? onOpen, onToggle;

  CalendarCategory? get category {
    for (final c in calendars?.calendars ?? <CalendarCategory>[]) {
      if (c.id == item.calendar) return c;
    }
    return null;
  }

  String get source => item.block == null && item.collection == null
      ? category?.name ?? 'Tasks'
      : sourceTitle ?? (item.collection != null ? 'Database' : 'Note');

  String get dateLabel {
    if (undated) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(
      item.startMs.toInt(),
      isUtc: !item.hasTime,
    );
    final date = '${d.day} ${months[d.month - 1].substring(0, 3)}';
    if (overdue) return date;
    final time =
        '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    if (showDate) return item.hasTime ? '$date · $time' : date;
    return item.hasTime ? time : '';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final edge =
        spaceColor(
          category?.color ?? item.spaceColor,
          c.dark ? Brightness.dark : Brightness.light,
        ) ??
        c.threadStrong;
    final titleColor = item.done ? c.textTertiary : c.textPrimary;
    // An untitled page carries an empty title; show its first line (passed in
    // as sourceTitle) the way the calendar and table do.
    final name = item.block == null && item.title.trim().isEmpty ? sourceTitle ?? '' : item.title;
    final title = Text(
      displayTitle(name),
      key: const ValueKey('short-item-title'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: ts(
        context.type.ui,
        titleColor,
        weight: Weight.strong,
      ).copyWith(decoration: item.done ? TextDecoration.lineThrough : null),
    );
    final time = dateLabel;
    final meta = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (item.hasTime && !overdue && !showDate) ...[
          Icon20(Ico.clock, size: IconSize.xs, color: c.iconTertiary),
          const Gap(Space.xxs),
        ],
        Flexible(
          child: Text(
            time,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: ts(
              context.type.uiSmall,
              overdue && !item.done ? c.inlineCodeText : c.textTertiary,
              mono: true,
            ),
          ),
        ),
      ],
    );
    final sourceWidget = _ItemSource(
      label: source,
      details:
          '${category?.name ?? 'Calendar'}${sourceTitle == null ? '' : ' · $sourceTitle'}',
      color: edge,
      task: item.block == null && item.collection == null,
      database: item.collection != null,
    );
    final agent = item.assignee == 'agent'
        ? Padding(
            padding: const EdgeInsets.only(left: Space.xs),
            child: Text(
              'Agent',
              key: const ValueKey('short-item-agent'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: ts(context.type.uiSmall, c.textTertiary),
            ),
          )
        : const SizedBox.shrink();
    final leading = item.kind == AgendaKind.task && checkbox
        ? Semantics(
            label: item.done
                ? 'Mark ${item.title} to do'
                : 'Complete ${item.title}',
            child: StacksCheckbox(
              checked: item.done,
              size: IconSize.md.px,
              intent: onToggle == null
                  ? null
                  : (done) => _ToggleItemIntent(item.page, item.block, done),
            ),
          )
        : item.collection != null
        ? DbIcon(DbIco.database, size: IconSize.md.px, color: c.iconTertiary)
        : item.kind == AgendaKind.mention
        ? PageIcon(icon: item.icon, size: IconSize.md.px, color: c.iconTertiary)
        : Icon20(
            item.hasTime ? Ico.clock : Ico.todo,
            size: IconSize.md,
            color: c.iconTertiary,
          );
    return Actions(
      actions: {
        _ToggleItemIntent: IntentAction<_ToggleItemIntent>(
          (_, _) => onToggle?.call(),
          enabled: (_) => !busy && onToggle != null,
        ),
      },
      child: Semantics(
      label:
          '${item.title}${item.done ? ', done' : ''}${overdue ? ', overdue' : ''}',
      child: BlockClip(
        borderRadius: Radii.ctl,
        child: Stack(
          children: [
            Hover(
              onTap: busy ? null : onOpen,
              background: c.bgPrimary,
              border: Border.all(color: c.borderSubtle),
              lift: 0,
              padding: const EdgeInsets.symmetric(horizontal: Space.md, vertical: Space.xs),
              child: LayoutBuilder(
                builder: (context, box) {
                  final compact = context.touch;
                  final narrowMeta = box.maxWidth < 400
                      ? Text(
                          time,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: ts(
                            context.type.uiSmall,
                            overdue && !item.done
                                ? c.inlineCodeText
                                : c.textTertiary,
                            mono: true,
                          ),
                        )
                      : meta;
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Hover(
                        lift: 0,
                        onTap: item.kind == AgendaKind.task && checkbox && !busy
                            ? onToggle
                            : null,
                        child: SizedBox(
                          width: compact ? Layout.minTapTarget : CalendarScreen.rowCheck,
                          height: compact ? Layout.minTapTarget : CalendarScreen.rowCheckHeight,
                          child: Center(child: leading),
                        ),
                      ),
                      const Gap(Space.xxs),
                      if (compact)
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              title,
                              const Gap(Space.hair),
                              Row(
                                children: [
                                  if (time.isNotEmpty) ...[
                                    meta,
                                    const Gap(Space.md),
                                  ],
                                  Flexible(child: sourceWidget),
                                  agent,
                                ],
                              ),
                            ],
                          ),
                        )
                      else if (box.maxWidth >= 520) ...[
                        Expanded(child: title),
                        agent,
                        if (time.isNotEmpty) ...[
                          const Gap(Space.md),
                          meta,
                        ],
                        const Gap(Space.lg),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: CalendarScreen.rowSource),
                          child: sourceWidget,
                        ),
                      ] else ...[
                        Expanded(flex: 5, child: title),
                        if (item.assignee == 'agent')
                          Flexible(flex: 3, fit: FlexFit.loose, child: agent),
                        if (time.isNotEmpty) ...[
                          const Gap(Space.md),
                          Flexible(
                            flex: 3,
                            fit: FlexFit.loose,
                            child: narrowMeta,
                          ),
                        ],
                        const Gap(Space.lg),
                        Flexible(
                          flex: 4,
                          fit: FlexFit.loose,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: (box.maxWidth * .38).clamp(0.0, 160.0),
                            ),
                            child: sourceWidget,
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
            ),
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              child: IgnorePointer(
                child: ColoredBox(color: edge, child: const SizedBox(width: Stroke.seam)),
              ),
            ),
          ],
        ),
      ),
    ),
    );
  }
}

class _ToggleItemIntent extends ValueIntent {
  const _ToggleItemIntent(this.page, this.block, this.done);
  final String page;
  final String? block;
  final bool done;
  @override
  List<Object?> get props => [page, block, done];
}

class _ItemSource extends StatefulWidget {
  const _ItemSource({
    required this.label,
    required this.details,
    required this.color,
    required this.task,
    required this.database,
  });
  final String label, details;
  final Color color;
  final bool task, database;
  @override
  State<_ItemSource> createState() => _ItemSourceState();
}

class _ItemSourceState extends State<_ItemSource> {
  final _portal = OverlayPortalController();
  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return OverlayPortal(
      controller: _portal,
      overlayChildBuilder: (context) {
        final rect = globalRectOf(this.context);
        final width = MediaQuery.sizeOf(context).width;
        return Positioned(
          left: rect.left.clamp(Space.sm, (width - CalendarScreen.details - Space.sm).clamp(Space.sm, width)),
          top: rect.bottom + Space.xs,
          child: IgnorePointer(
            child: MenuSurface(
              width: CalendarScreen.details,
              padding: const EdgeInsets.all(Space.md),
              child: Text(
                widget.details,
                style: ts(context.type.uiSmall, c.textSecondary),
              ),
            ),
          ),
        );
      },
      child: MouseRegion(
        onEnter: (_) {
          if (!context.touch) _portal.show();
        },
        onExit: (_) => _portal.hide(),
        child: Semantics(
          label: widget.details,
          button: true,
          child: Hover(
            onTap: () {
              _portal.hide();
              showModalPanel<void>(
                context,
                (_) => Padding(
                  padding: const EdgeInsets.all(Space.lg),
                  child: Text(
                    widget.details,
                    style: ts(context.type.ui, c.textSecondary),
                  ),
                ),
                width: Widths.dialog,
                shrink: true,
              );
            },
            lift: 0,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.task)
                  Container(
                    width: CalendarScreen.detailsDot,
                    height: CalendarScreen.detailsDot,
                    decoration: BoxDecoration(
                      color: widget.color,
                      shape: BoxShape.circle,
                    ),
                  )
                else if (widget.database)
                  DbIcon(DbIco.database, size: IconSize.xs.px, color: c.iconTertiary)
                else
                  Icon20(Ico.page, size: IconSize.xs, color: c.iconTertiary),
                const Gap(Space.xs),
                Flexible(
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ts(context.type.uiSmall, c.textTertiary),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
