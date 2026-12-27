// Fullscreen mobile sidebar overlay:
// - Header: Close `×` on left aligned with `☰`, Scratch icon + sync, Settings on right.
// - Top Search bar (`Search pages, tasks, notes…`) because fullscreen overlay covers top-right search.
// - Single `Today` row ONLY when away from Today/Calendar (`×` returns when already there).
// - Pinned, Recent (deduped against Pinned), persistent collapsible Pages tree with 6 px dots.
// - Sidebar-only footer: `+ New page` + `Trash` + feedback.

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../features/settings/settings_screen.dart';
import '../features/sync/conflicts.dart' show ConflictRailGroup;
import '../features/sync/sync_indicator.dart';
import '../features/trash/trash_panel.dart';
import '../features/updates/updates_settings.dart' show UpdateRailRow;
import '../state/app_state.dart';
import '../state/pages_store.dart';
import '../state/tree_store.dart';
import '../ui/app_name.dart';
import '../ui/icon_x.dart';
import '../ui/ui.dart';
import 'mobile_page_history.dart';
import 'navigation.dart';
import 'search.dart';
import 'sidebar.dart' show feedbackButtonLabel, sendFeedback;

Future<void> openMobileSidebar(
  BuildContext context, {
  required bool onTodayOrCalendar,
  String? currentPageId,
}) async {
  final callerHistory = MobilePageHistoryScope.maybeOf(context);
  final nav =
      PageStackScope.maybeOf(context)?.navigator ?? Navigator.of(context);
  await nav.push<void>(
    pageRoute<void>(
      (routeCtx) => RouteDismissActions(
        child: _MobileSidebarScreen(
          callerContext: nav.overlay?.context ?? context,
          callerHistory: callerHistory,
          onTodayOrCalendar: onTodayOrCalendar,
          currentPageId: currentPageId,
        ),
      ),
      motion: Motion.of(context),
      slide: true,
      fromLeft: true,
      bidirectional: true,
      settings: const RouteSettings(name: '/sidebar'),
    ),
  );
}

class _SidebarSearchIntent extends Intent {
  const _SidebarSearchIntent();
}

class _SidebarTodayIntent extends Intent {
  const _SidebarTodayIntent();
}

class _SidebarSettingsIntent extends Intent {
  const _SidebarSettingsIntent();
}

class _SidebarNewPageIntent extends Intent {
  const _SidebarNewPageIntent();
}

class _SidebarTrashIntent extends Intent {
  const _SidebarTrashIntent();
}

class _MobileSidebarScreen extends StatefulWidget {
  const _MobileSidebarScreen({
    required this.callerContext,
    required this.callerHistory,
    required this.onTodayOrCalendar,
    this.currentPageId,
  });

  final BuildContext callerContext;
  final MobilePageHistoryState? callerHistory;
  final bool onTodayOrCalendar;
  final String? currentPageId;

  @override
  State<_MobileSidebarScreen> createState() => _MobileSidebarScreenState();
}

class _MobileSidebarScreenState extends State<_MobileSidebarScreen> {
  @override
  void initState() {
    super.initState();
    final tree = context.read<TreeStore>();
    if (!tree.favoritesLoaded) tree.loadFavorites();
  }

  void _dismissThen(VoidCallback fn) {
    Navigator.of(context).pop();
    if (widget.callerContext.mounted) fn();
  }

  void _openPage(String id, String title) {
    Navigator.of(context).pop();
    if (!widget.callerContext.mounted) return;
    if (id == widget.currentPageId) return;
    unawaited(
      openPage(
        widget.callerContext,
        id,
        title,
        mobileHistory: widget.callerHistory,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final ty = context.type;
    final mq = MediaQuery.of(context);
    final tree = context.watch<TreeStore>();
    final pages = context.watch<PagesStore>();

    final favs = tree.favorites;
    final favIds = {for (final f in favs) f.id};
    final recent = [
      for (final id in tree.visited)
        if (!favIds.contains(id) && pages.meta(id) != null) pages.meta(id)!,
    ].take(4).toList();
    final rows = [
      for (final r in tree.visibleRows())
        if (!r.placeholder) r,
    ];
    final favRows = [
      for (final r in tree.favoriteRows())
        if (!r.placeholder) r,
    ];

    return Actions(
      actions: {
        _SidebarSearchIntent: IntentAction<_SidebarSearchIntent>(
          (_, _) => _dismissThen(
            () => pushScreen<void>(
              widget.callerContext,
              (_) => const SearchScreen(),
              name: '/search',
            ),
          ),
        ),
        _SidebarTodayIntent: IntentAction<_SidebarTodayIntent>(
          (_, _) => _dismissThen(() => goHome(widget.callerContext)),
        ),
        _SidebarSettingsIntent: IntentAction<_SidebarSettingsIntent>(
          (_, _) => _dismissThen(() => showSettings(widget.callerContext)),
        ),
        _SidebarNewPageIntent: IntentAction<_SidebarNewPageIntent>(
          (_, _) => _dismissThen(
            () => unawaited(
              createPage(
                widget.callerContext,
                mobileHistory: widget.callerHistory,
              ),
            ),
          ),
        ),
        _SidebarTrashIntent: IntentAction<_SidebarTrashIntent>(
          (_, _) => _dismissThen(() => showTrash(widget.callerContext)),
        ),
      },
      child: ColoredBox(
        key: const ValueKey('mobile-sidebar'),
        color: c.bgSecondary,
        child: Padding(
          padding: EdgeInsets.only(top: mq.padding.top, bottom: mq.padding.bottom),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header: Close `×` on top-left (same slot as `☰`), Scratch icon + sync, Settings on right.
              SizedBox(
                height: Layout.topbarHeight,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Space.xs),
                  child: Row(
                    children: [
                      const Button.icon(
                        Ico.close,
                        key: ValueKey('mobile-sidebar-close'),
                        intent: DismissIntent(),
                        size: ControlSize.xl,
                        glyph: IconSize.lg,
                        semanticLabel: 'Close sidebar',
                      ),
                      const Gap(Space.xs),
                      const ScratchAppIcon(size: IconSize.lg),
                      const Gap(Space.sm),
                      Text(
                        appName,
                        style: tsDisplay(
                          ty.h3,
                          c.textPrimary,
                          weight: Weight.display,
                        ),
                      ),
                      const Gap(Space.sm),
                      const SyncIndicator(showLabel: false),
                      const Spacer(),
                      Button.icon(
                        Ico.settings,
                        key: const ValueKey('pages-settings'),
                        intent: const _SidebarSettingsIntent(),
                        size: ControlSize.xl,
                        glyph: IconSize.lg,
                        color: c.iconSecondary,
                        semanticLabel: 'Settings',
                      ),
                    ],
                  ),
                ),
              ),
              // Search trigger right below header (fullscreen sidebar covers top-right Search).
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  Space.lg,
                  Space.xxs,
                  Space.lg,
                  Space.sm,
                ),
                child: ControlMark(
                  intent: const _SidebarSearchIntent(),
                  control: Hover,
                  controlKey: const ValueKey('mobile-sidebar-search'),
                  label: 'Search pages, tasks, notes',
                  child: Hover(
                    key: const ValueKey('mobile-sidebar-search'),
                    onTap: () => _dismissThen(
                      () => pushScreen<void>(
                        widget.callerContext,
                        (_) => const SearchScreen(),
                        name: '/search',
                      ),
                    ),
                    background: c.bgPrimary,
                    hoverBackground: c.bgHover,
                    borderRadius: Radii.ctl,
                    child: Container(
                      constraints: BoxConstraints(minHeight: ControlSize.xl.height),
                      padding: const EdgeInsets.symmetric(horizontal: Space.md),
                      decoration: BlockDecoration(
                        borderRadius: Radii.ctl,
                        border: Border.all(color: c.border),
                      ),
                      child: Row(
                        children: [
                          Icon20(
                            Ico.search,
                            size: IconSize.md,
                            color: c.iconTertiary,
                          ),
                          const Gap(Space.sm),
                          Expanded(
                            child: Text(
                              'Search pages, tasks, notes…',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: ts(ty.ui, c.textTertiary),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              // Scrollable navigation body.
              Expanded(
                child: ListView(
                  key: const ValueKey('pages-list'),
                  padding: const EdgeInsets.only(bottom: Space.lg),
                  children: [
                    if (!widget.onTodayOrCalendar)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          Space.md,
                          0,
                          Space.md,
                          Space.sm,
                        ),
                        child: ControlMark(
                          intent: const _SidebarTodayIntent(),
                          control: Hover,
                          controlKey: const ValueKey('mobile-sidebar-today'),
                          label: 'Today',
                          child: Hover(
                            key: const ValueKey('mobile-sidebar-today'),
                            onTap: () => _dismissThen(
                              () => goHome(widget.callerContext),
                            ),
                            borderRadius: Radii.ctl,
                            padding: const EdgeInsets.symmetric(
                              horizontal: Space.sm,
                            ),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(
                                minHeight: MobileTree.row,
                              ),
                              child: Row(
                                children: [
                                  Icon20(
                                    Ico.home,
                                    size: IconSize.lg,
                                    color: c.iconPrimary,
                                  ),
                                  const Gap(Space.md),
                                  Text(
                                    'Today',
                                    style: ts(
                                      ty.body,
                                      c.textPrimary,
                                      weight: Weight.strong,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (favRows.isNotEmpty) ...[
                      const _SidebarSection('Pinned'),
                      for (final r in favRows)
                        _MobileTreeTile(
                          row: r,
                          fav: true,
                          selected: r.page.id == widget.currentPageId,
                          onOpen: () => _openPage(r.page.id, r.page.title),
                        ),
                      const Gap(Space.xs),
                    ],
                    if (recent.isNotEmpty) ...[
                      const _SidebarSection('Recent'),
                      for (final m in recent)
                        _MobileRecentTile(
                          meta: m,
                          selected: m.id == widget.currentPageId,
                          onOpen: () => _openPage(m.id, m.title),
                        ),
                      const Gap(Space.xs),
                    ],
                    const _SidebarSection('Pages'),
                    for (final r in rows)
                      _MobileTreeTile(
                        row: r,
                        selected: r.page.id == widget.currentPageId,
                        onOpen: () => _openPage(r.page.id, r.page.title),
                      ),
                    if (rows.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: Space.xl,
                          vertical: Space.md,
                        ),
                        child: Text(
                          'No pages yet.',
                          style: ts(ty.body, c.textSecondary),
                        ),
                      ),
                    const ConflictRailGroup(),
                    const UpdateRailRow(),
                  ],
                ),
              ),
              // Footer: + New page, Trash, Feedback.
              Container(
                decoration: BoxDecoration(
                  color: c.bgSecondary,
                  border: Border(top: BorderSide(color: c.border)),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: Space.lg,
                  vertical: Space.md,
                ),
                child: Row(
                  children: [
                    const Expanded(
                      child: Button.primary(
                        key: ValueKey('new-page'),
                        label: 'New page',
                        icon: Ico.plus,
                        size: ControlSize.xl,
                        intent: _SidebarNewPageIntent(),
                      ),
                    ),
                    const Gap(Space.sm),
                    IconBtnX(
                      Ix.feedback,
                      key: const ValueKey('pages-feedback'),
                      size: ControlSize.xl,
                      glyph: IconSize.lg,
                      color: c.iconSecondary,
                      onTap: () => _dismissThen(
                        () => sendFeedback(widget.callerContext),
                      ),
                      semanticLabel: feedbackButtonLabel,
                      tooltip: 'Send feedback',
                    ),
                    const Button.icon(
                      Ico.trash,
                      key: ValueKey('pages-trash'),
                      size: ControlSize.xl,
                      glyph: IconSize.lg,
                      semanticLabel: 'Trash',
                      intent: _SidebarTrashIntent(),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SidebarSection extends StatelessWidget {
  const _SidebarSection(this.label);
  final String label;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        Space.xl,
        Space.md,
        Space.xl,
        Space.xxs,
      ),
      child: Text(
        label,
        style: ts(context.type.uiSmall, c.textSecondary, weight: Weight.strong),
      ),
    );
  }
}

class _MobileTreeTile extends StatelessWidget {
  const _MobileTreeTile({
    required this.row,
    required this.onOpen,
    this.fav = false,
    this.selected = false,
  });

  final TreeRow row;
  final bool fav;
  final bool selected;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final tree = context.watch<TreeStore>();
    final pages = context.watch<PagesStore>();
    final p = row.page;
    final scope = fav ? 'pages-fav-${row.root}-' : 'pages-';
    final ancestors = pages.ancestors(p.id);
    final spaceName = p.parent == null || ancestors.isEmpty
        ? pages.meta(p.id)?.color
        : ancestors.first.color;
    final expanded = tree.isExpanded(p.id, fav: fav);
    final canExpand = p.childCount > 0 || expanded;
    final indent = Space.sm + MobileTree.indent * row.depth;

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: Space.sm,
        vertical: Space.hair,
      ),
      child: Hover(
        key: ValueKey('$scope${p.id}'),
        onTap: onOpen,
        selected: selected,
        selectedColor: c.accent.withValues(alpha: Alpha.tint),
        borderRadius: Radii.ctl,
        padding: EdgeInsets.only(left: indent, right: Space.md),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: MobileTree.row),
          child: Row(
            children: [
              if (canExpand)
                GestureDetector(
                  key: ValueKey('${scope}toggle-${p.id}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => tree.toggle(p.id, fav: fav),
                  child: SizedBox(
                    width: Layout.minTapTarget,
                    height: MobileTree.row,
                    child: Center(
                      child: Icon20(
                        expanded ? Ico.chevronDown : Ico.chevronRight,
                        size: IconSize.sm,
                        color: c.iconSecondary,
                      ),
                    ),
                  ),
                )
              else
                const Gap(Layout.minTapTarget),
              if (p.parent == null && spaceName != null && spaceName != 'none') ...[
                SpaceColorDot(spaceName),
                const Gap(Space.sm),
              ],
              PageIcon(
                icon: p.icon,
                size: IconSize.md.px,
                color: selected ? c.accentInk : c.iconSecondary,
              ),
              const Gap(Space.sm),
              Expanded(
                child: PageLabel(
                  id: p.id,
                  title: p.title,
                  style: ts(
                    context.type.body,
                    selected ? c.accentInk : c.textPrimary,
                    weight: selected ? Weight.strong : Weight.regular,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MobileRecentTile extends StatelessWidget {
  const _MobileRecentTile({
    required this.meta,
    required this.onOpen,
    this.selected = false,
  });

  final PageMeta meta;
  final bool selected;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final pages = context.watch<PagesStore>();
    final ancestors = pages.ancestors(meta.id);
    final spaceName = ancestors.isEmpty ? meta.color : ancestors.first.color;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: Space.sm,
        vertical: Space.hair,
      ),
      child: Hover(
        key: ValueKey('mobile-recent-${meta.id}'),
        onTap: onOpen,
        selected: selected,
        selectedColor: c.accent.withValues(alpha: Alpha.tint),
        borderRadius: Radii.ctl,
        padding: const EdgeInsets.only(
          left: Space.sm + Layout.minTapTarget,
          right: Space.md,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: MobileTree.row),
          child: Row(
            children: [
              if (spaceName != null) ...[
                SpaceColorDot(spaceName),
                const Gap(Space.sm),
              ],
              PageIcon(
                icon: meta.icon,
                size: IconSize.md.px,
                color: selected ? c.accentInk : c.iconSecondary,
              ),
              const Gap(Space.sm),
              Expanded(
                child: PageLabel(
                  id: meta.id,
                  title: meta.title,
                  style: ts(
                    context.type.body,
                    selected ? c.accentInk : c.textPrimary,
                    weight: selected ? Weight.strong : Weight.regular,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
