// View settings (the sliders button of the toolbar): the view's name, the
// layout picker, property visibility and order, filter, sort, group, the
// layout's own options, where pages open, and duplicate or delete. A
// popover, or a sheet on a compact screen. Also the layout picker used to add
// a view, and the active tab's menu.

import 'package:flutter/widgets.dart';

import '../../core/models.dart';
import '../../registry/property_registry.dart';
import '../../registry/view_registry.dart';
import '../../state/collection_store.dart';
import '../../ui/ui.dart';
import '../../ui/database/config.dart';
import 'agenda_settings.dart';
import 'controller.dart';
import '../../ui/database/db_icons.dart';
import 'filter_editor.dart';
import 'property_menu.dart';
import '../../ui/database/values.dart';
import '../../ui/database/widgets.dart';
import '../../ui/database/db_tokens.dart';

/// The icon of layout [k].
DbIco layoutIcon(ViewKind k) => viewRegistry.of(k)?.icon ?? switch (k) {
      ViewKind.table => DbIco.table,
      ViewKind.list => DbIco.list,
      ViewKind.board => DbIco.board,
      ViewKind.calendar => DbIco.calendar,
      ViewKind.gallery => DbIco.gallery,
      ViewKind.timeline => DbIco.timeline,
    };

/// A view's name field with its layout's icon in front. [Field.leading] takes
/// only the kit's own icons, and most layouts are drawn here.
Widget _nameRow(BuildContext context, ViewKind kind, Widget field) => Row(children: [
      const Gap(Space.sm),
      DbIcon(layoutIcon(kind), color: context.colors.iconSecondary),
      const Gap(Space.md),
      Expanded(child: field),
    ]);

const _layoutOrder = [ViewKind.table, ViewKind.board, ViewKind.timeline, ViewKind.calendar, ViewKind.list, ViewKind.gallery];

const _layoutHelp = {
  ViewKind.table: 'Table with types to store and view any kind of structured data',
  ViewKind.board: 'Board grouped by any select or status property',
  ViewKind.timeline: 'Timeline of pages with a date range',
  ViewKind.calendar: 'Calendar of pages by a date property',
  ViewKind.list: 'Minimal list of pages',
  ViewKind.gallery: 'Grid of cards with previews',
};

/// Makes sure [store] has what layout [k] needs (a date property for a
/// calendar or timeline, a groupable one for a board), adding one
/// when there is none. Returns the property key to use.
Future<String?> _ensureLayoutProp(CollectionStore store, ViewKind k) async {
  if (k == ViewKind.calendar || k == ViewKind.timeline) {
    return store.firstDateKey() ?? await store.addProperty(PropKind.date, name: 'Date');
  }
  if (k == ViewKind.board) {
    return store.firstGroupKey() ?? await store.addProperty(PropKind.status, name: 'Status');
  }
  return null;
}

/// Adds a view of layout [k] and shows it.
Future<void> addViewOf(CollectionStore store, ViewKind k) async {
  await _ensureLayoutProp(store, k);
  await store.addView(k);
}

/// Switches view [v] to layout [k].
Future<void> changeLayout(CollectionStore store, ViewDef v, ViewKind k) async {
  if (v.kind == k) return;
  final key = await _ensureLayoutProp(store, k);
  final cur = store.views.firstWhere((x) => x.id == v.id, orElse: () => v);
  final defaultName = cur.name == viewKindLabel(cur.kind) || cur.name == viewLabel(cur.kind);
  await store.updateView(cur.copyWith(
    kind: k,
    name: defaultName ? viewLabel(k) : null,
    groupBy: k == ViewKind.board ? (cur.groupBy ?? key) : null,
    dateProp: (k == ViewKind.calendar || k == ViewKind.timeline) ? (cur.dateProp ?? key) : null,
  ));
}

/// The 3x2 grid of layouts.
class LayoutGrid extends StatelessWidget {
  const LayoutGrid({super.key, required this.current, required this.onPick});
  final ViewKind? current;
  final ValueChanged<ViewKind> onPick;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget tile(ViewKind k) {
      final sel = k == current;
      final fg = sel ? c.accent : c.textSecondary;
      return Expanded(
        child: Padding(
          padding: const EdgeInsets.all(Space.xxs),
          child: Hover(
            key: ValueKey('layout-${k.name}'),
            onTap: () => onPick(k),
            radius: Radii.md,
            child: Container(
              constraints: const BoxConstraints(minHeight: Db.layoutTile),
              decoration: BlockDecoration(
                border: Border.all(color: sel ? c.accent : c.border, width: sel ? Stroke.regular : Stroke.hair),
                borderRadius: BorderRadius.circular(Radii.md),
              ),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                DbIcon(layoutIcon(k), size: IconSize.lg.px, color: fg),
                const Gap(Space.xs),
                Text(viewLabel(k), style: ts(context.type.uiSmall, fg, weight: sel ? Weight.strong : Weight.regular)),
              ]),
            ),
          ),
        ),
      );
    }

    return Column(mainAxisSize: MainAxisSize.min, children: [
      Row(children: [for (final k in _layoutOrder.take(3)) tile(k)]),
      Row(children: [for (final k in _layoutOrder.skip(3)) tile(k)]),
    ]);
  }
}

/// "+" next to the tabs: picks a layout and adds a view.
Future<void> showAddView(BuildContext anchor, CollectionStore store) async {
  final k = await showPanel<ViewKind>(
    anchor,
    globalRectOf(anchor),
    (ctx) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const MenuHeader('Add a view'),
      LayoutGrid(current: null, onPick: (k) => Navigator.of(ctx).pop(k)),
    ]),
    width: 300,
  );
  if (k != null) await addViewOf(store, k);
}

/// The layouts in a tab's menu, in the order of the view block sketch.
const tabLayoutOrder = [ViewKind.list, ViewKind.table, ViewKind.board, ViewKind.calendar, ViewKind.gallery, ViewKind.timeline];

/// The menu of the active tab: rename, layout, edit view, duplicate, delete.
Future<void> showViewMenu(BuildContext anchor, DbController ctl, ViewDef v) {
  final store = ctl.store;
  final name = TextEditingController(text: v.name);
  void rename() {
    final n = name.text.trim();
    final cur = store.views.where((x) => x.id == v.id).firstOrNull;
    if (cur != null && n.isNotEmpty && n != cur.name) store.updateView(cur.copyWith(name: n));
  }

  return showPanel<void>(
    anchor,
    globalRectOf(anchor),
    (ctx) => Actions(
      actions: {
        _TabLayoutIntent: IntentAction<_TabLayoutIntent>((i, c) {
          Navigator.of(c).pop();
          final cur = store.views.where((x) => x.id == v.id).firstOrNull ?? v;
          changeLayout(store, cur, i.kind);
        }),
        _EditViewFromTabIntent: IntentAction<_EditViewFromTabIntent>((_, c) {
          Navigator.of(c).pop();
          showViewSettings(anchor, ctl);
        }),
        _DuplicateViewFromTabIntent: IntentAction<_DuplicateViewFromTabIntent>((_, c) {
          Navigator.of(c).pop();
          store.duplicateView(v);
        }),
        _DeleteViewFromTabIntent: IntentAction<_DeleteViewFromTabIntent>((_, c) {
          Navigator.of(c).pop();
          store.deleteView(v);
        }),
      },
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.only(bottom: Space.xxs),
          child: _nameRow(
            ctx,
            v.kind,
            Field(
              key: const ValueKey('view-name'),
              controller: name,
              onSubmitted: (_) => Navigator.of(ctx).pop(),
            ),
          ),
        ),
        const MenuHeader('Layout'),
        for (final k in tabLayoutOrder)
          dbItem(ctx, viewLabel(k), layoutIcon(k),
              key: ValueKey('view-layout-${k.name}'),
              selected: k == v.kind,
              trailing: k == v.kind ? Icon20(Ico.check, size: IconSize.sm, color: ctx.colors.accent) : null,
              intent: _TabLayoutIntent(k)),
        const MenuSeparator(),
        dbItem(ctx, 'Edit view', DbIco.sliders, key: const ValueKey('view-edit'), intent: const _EditViewFromTabIntent()),
        dbItem(ctx, 'Duplicate view', null, ico: Ico.duplicate, key: const ValueKey('view-duplicate'), intent: const _DuplicateViewFromTabIntent()),
        if (store.canDeleteView(v))
          dbItem(ctx, 'Delete view', null, ico: Ico.trash, danger: true, key: const ValueKey('view-delete'), intent: const _DeleteViewFromTabIntent()),
      ]),
    ),
  ).whenComplete(() {
    rename();
    name.dispose();
  });
}

/// The view settings panel.
Future<void> showViewSettings(BuildContext anchor, DbController ctl, {bool layout = false}) => showPanel<void>(
      anchor,
      globalRectOf(anchor),
      (ctx) => ViewSettings(ctl: ctl, anchor: anchor, startOnLayout: layout),
      width: 290,
    );

enum _Page { main, layout, properties, group, openIn, agenda }

class ViewSettings extends StatefulWidget {
  const ViewSettings({super.key, required this.ctl, required this.anchor, this.startOnLayout = false});
  final DbController ctl;
  final BuildContext anchor;
  final bool startOnLayout;

  @override
  State<ViewSettings> createState() => _ViewSettingsState();
}

class _ViewSettingsState extends State<ViewSettings> {
  late _Page page = widget.startOnLayout ? _Page.layout : _Page.main;
  late final _name = TextEditingController(text: widget.ctl.view?.name ?? '');
  AgendaSettings _agenda = const AgendaSettings(role: AgendaRole.auto);
  bool _agendaLoaded = false, _agendaSaving = false;
  int _agendaGeneration = 0;
  String? _agendaError;

  CollectionStore get store => widget.ctl.store;

  @override
  void initState() {
    super.initState();
    store.addListener(_changed);
    store.feed.addListener(_agendaChanged);
    _loadAgenda();
  }

  void _agendaChanged(ChangeBatch batch) {
    if (batch.reset || batch.changes.any((c) => c.page == store.collection)) _loadAgenda();
  }

  Future<void> _loadAgenda() async {
    final generation = ++_agendaGeneration;
    try {
      final settings = await store.vault.run((v) => v.agendaSettings(collection: store.collection));
      if (mounted && generation == _agendaGeneration && !_agendaSaving) {
        setState(() { _agenda = settings; _agendaLoaded = true; });
      }
    } catch (e) {
      if (mounted) setState(() => _agendaError = 'Could not load Today settings: $e');
    }
  }

  Future<void> _saveAgenda(AgendaSettings settings) async {
    if (_agendaSaving || !_agendaLoaded) return;
    ++_agendaGeneration;
    final previous = _agenda;
    setState(() { _agenda = settings; _agendaSaving = true; _agendaError = null; });
    try {
      await store.vault.run((v) => v.setAgendaSettings(collection: store.collection, settings: settings), writes: true);
    } catch (e) {
      if (mounted) setState(() { _agenda = previous; _agendaError = 'Could not save Today settings: $e'; });
    } finally {
      if (mounted) setState(() => _agendaSaving = false);
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    store.removeListener(_changed);
    store.feed.removeListener(_agendaChanged);
    final v = store.view;
    final n = _name.text.trim();
    if (v != null && n.isNotEmpty && n != v.name) store.updateView(v.copyWith(name: n));
    _name.dispose();
    super.dispose();
  }

  void _close() => Navigator.of(context).maybePop();

  @override
  Widget build(BuildContext context) {
    final v = store.view;
    if (v == null) return const SizedBox.shrink();
    final child = switch (page) {
      _Page.main => _main(context, v),
      _Page.layout => _layout(context, v),
      _Page.properties => _properties(context, v),
      _Page.group => _group(context, v),
      _Page.openIn => _openIn(context, v),
      _Page.agenda => _agendaPage(context),
    };
    return Actions(
      actions: {
        _SetSettingsPageIntent: IntentAction<_SetSettingsPageIntent>((i, _) => setState(() => page = i.page)),
        _OpenFilterFromSettingsIntent: IntentAction<_OpenFilterFromSettingsIntent>((_, _) {
          final a = widget.anchor;
          _close();
          filterButton(a, store);
        }),
        _OpenSortFromSettingsIntent: IntentAction<_OpenSortFromSettingsIntent>((_, _) {
          final a = widget.anchor;
          _close();
          sortButton(a, store);
        }),
        _DuplicateViewIntent: IntentAction<_DuplicateViewIntent>((_, _) {
          _close();
          store.duplicateView(v);
        }),
        _DeleteViewIntent: IntentAction<_DeleteViewIntent>((_, _) {
          _close();
          store.deleteView(v);
        }),
        _RunViewOptionIntent: IntentAction<_RunViewOptionIntent>((i, ctx) => i.option.onTap(ctx, globalRectOf(ctx))),
        _PropertyRowIntent: IntentAction<_PropertyRowIntent>((_, _) {}, enabled: (_) => false),
        _NewPropertyIntent: IntentAction<_NewPropertyIntent>((_, ctx) async {
          final kind = await pickPropertyType(ctx, globalRectOf(ctx));
          if (kind != null) await store.addProperty(kind, inView: v);
        }),
        _GroupByPropIntent: IntentAction<_GroupByPropIntent>((i, _) => store.updateView(v.copyWith(groupBy: i.propKey))),
        _ToggleHideEmptyGroupsIntent: IntentAction<_ToggleHideEmptyGroupsIntent>(
          (_, _) => store.updateConfig(v, (c) => c.hideEmptyGroups = !c.hideEmptyGroups),
        ),
        _ToggleColorColumnsIntent: IntentAction<_ToggleColorColumnsIntent>(
          (_, _) => store.updateConfig(v, (c) => c.colorColumns = !c.colorColumns),
        ),
        _ToggleGroupVisibilityIntent: IntentAction<_ToggleGroupVisibilityIntent>(
          (i, _) => store.updateConfig(v, (c) {
            final h = c.hiddenGroups;
            h.contains(i.groupKey) ? h.remove(i.groupKey) : h.add(i.groupKey);
            c.hiddenGroups = h;
          }),
        ),
        _SetAgendaRoleIntent: IntentAction<_SetAgendaRoleIntent>(
          (i, _) => _saveAgenda(AgendaSettings(role: i.role, dateProp: _agenda.dateProp)),
          enabled: (_) => _agendaLoaded && !_agendaSaving,
        ),
        _SetAgendaDateIntent: IntentAction<_SetAgendaDateIntent>(
          (i, _) => _saveAgenda(AgendaSettings(role: _agenda.role, dateProp: i.propKey)),
          enabled: (_) => _agendaLoaded && !_agendaSaving,
        ),
        _SetOpenInIntent: IntentAction<_SetOpenInIntent>(
          (i, _) => store.updateConfig(v, (c) => c.openInValue = i.openIn),
        ),
      },
      child: child,
    );
  }

  Widget _col(List<Widget> children) =>
      Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: children);

  Widget _main(BuildContext context, ViewDef v) {
    final rules = Filters.count(v.filter);
    final group = store.groupDef;
    return _col([
      Padding(
        padding: const EdgeInsets.fromLTRB(Space.hair, Space.hair, Space.hair, Space.xs),
        child: Text('View settings', style: ts(context.type.ui, context.colors.textPrimary, weight: Weight.strong)),
      ),
      Padding(
        padding: const EdgeInsets.only(bottom: Space.xxs),
        child: _nameRow(
          context,
          v.kind,
          Field(key: const ValueKey('settings-name'), controller: _name),
        ),
      ),
      dbItem(context, 'Layout', layoutIcon(v.kind),
          key: const ValueKey('settings-layout'),
          trailing: menuValue(context, viewLabel(v.kind)),
          intent: const _SetSettingsPageIntent(_Page.layout)),
      const MenuSeparator(),
      dbItem(context, 'Properties', DbIco.eye,
          key: const ValueKey('settings-properties'),
          trailing: menuValue(context, '${v.visibleProps.length} shown'),
          intent: const _SetSettingsPageIntent(_Page.properties)),
      dbItem(context, 'Filter', DbIco.filter,
          key: const ValueKey('settings-filter'),
          trailing: menuValue(context, rules == 0 ? 'None' : '$rules ${rules == 1 ? 'rule' : 'rules'}'),
          intent: const _OpenFilterFromSettingsIntent()),
      dbItem(context, 'Sort', DbIco.sort,
          key: const ValueKey('settings-sort'),
          trailing: menuValue(context, v.sorts.isEmpty ? 'None' : '${v.sorts.length} ${v.sorts.length == 1 ? 'sort' : 'sorts'}'),
          intent: const _OpenSortFromSettingsIntent()),
      if (v.kind == ViewKind.board)
        dbItem(context, 'Group', DbIco.group,
            key: const ValueKey('settings-group'),
            trailing: menuValue(context, group?.name ?? 'None'),
            intent: const _SetSettingsPageIntent(_Page.group)),
      ..._layoutOptions(context, v),
      dbItem(context, 'Show in Today', DbIco.calendar,
          key: const ValueKey('settings-agenda'),
          trailing: menuValue(context, _agendaLoaded ? agendaSettingsLabel(store.schema, _agenda) : '…'),
          intent: const _SetSettingsPageIntent(_Page.agenda)),
      // A wider screen opens every row as a sheet; the setting stays in the
      // config.
      if (context.sizeClass.isCompact)
        dbItem(context, 'Open pages in', DbIco.peekSide,
          key: const ValueKey('settings-open-in'),
          trailing: menuValue(context, _openLabel(v.cfg.openIn(v.kind))),
          intent: const _SetSettingsPageIntent(_Page.openIn)),
      const MenuSeparator(),
      dbItem(context, 'Duplicate view', null, ico: Ico.duplicate, key: const ValueKey('settings-duplicate'), intent: const _DuplicateViewIntent()),
      if (store.canDeleteView(v))
        dbItem(context, 'Delete view', null, ico: Ico.trash, danger: true, key: const ValueKey('settings-delete'), intent: const _DeleteViewIntent()),
    ]);
  }

  List<Widget> _layoutOptions(BuildContext context, ViewDef v) {
    final t = viewRegistry.of(v.kind);
    final opts = t?.options?.call(context, ViewArgs(store: store, view: v, ctl: widget.ctl, inline: false, gutter: 0));
    if (opts == null || opts.isEmpty) return const [];
    return [
      const MenuSeparator(),
      for (final o in opts)
        dbItem(context, o.label, o.icon,
            key: ValueKey('opt-${o.label}'), trailing: o.value, intent: _RunViewOptionIntent(o)),
    ];
  }

  static String _openLabel(OpenIn o) => switch (o) {
        OpenIn.sidePeek => 'Side peek',
        OpenIn.centerPeek => 'Center peek',
        OpenIn.fullPage => 'Full page',
      };

  Widget _layout(BuildContext context, ViewDef v) => _col([
        menuBack(context, 'Layout', const _SetSettingsPageIntent(_Page.main)),
        LayoutGrid(current: v.kind, onPick: (k) => changeLayout(store, v, k)),
        Padding(
          padding: const EdgeInsets.fromLTRB(Space.xxs, Space.sm, Space.xxs, Space.xxs),
          child: Text(_layoutHelp[v.kind] ?? '', style: ts(context.type.uiSmall, context.colors.textTertiary)),
        ),
        ..._layoutOptions(context, v),
        dbItem(context, 'Open pages in', null,
            trailing: menuValue(context, _openLabel(v.cfg.openIn(v.kind))), intent: const _SetSettingsPageIntent(_Page.openIn)),
      ]);

  Widget _properties(BuildContext context, ViewDef v) {
    final c = context.colors;
    final shown = store.visibleProps(v);
    final hidden = store.hiddenProps(v);
    Widget row(PropDef? d, bool visible, {int? index}) {
      final item = dbItem(
        context,
        d?.name ?? 'Name',
        propIcon(d),
        key: ValueKey('vis-prop-${d?.name ?? 'Name'}'),
        trailing: d == null
            ? null
            : Button.icon(visible ? Ico.eye : Ico.eyeOff,
                key: ValueKey('toggle-${d.name}'),
                size: ControlSize.xs,
                color: visible ? c.iconSecondary : c.iconTertiary,
                semanticLabel: visible ? 'Hide' : 'Show',
                intent: Run(() => store.updateView(v.copyWith(
                    visibleProps: visible ? ([...v.visibleProps]..remove(d.key)) : [...v.visibleProps, d.key])))),
        intent: _PropertyRowIntent(d?.key ?? BuiltinKeys.title),
      );
      if (index == null) return item;
      return ReorderableDragStartListener(key: ValueKey('drag-${d!.key}'), index: index, child: item);
    }

    return _col([
      menuBack(context, 'Properties', const _SetSettingsPageIntent(_Page.main)),
      row(null, true),
      if (shown.isNotEmpty)
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: Db.settingsList),
          child: ReorderableList(
            shrinkWrap: true,
            itemCount: shown.length,
            onReorderItem: (from, to) {
              final keys = [for (final d in shown) d.key];
              final k = keys.removeAt(from);
              keys.insert(to, k);
              store.updateView(v.copyWith(visibleProps: keys));
            },
            itemBuilder: (_, i) => KeyedSubtree(key: ValueKey('vp-${shown[i].key}'), child: row(shown[i], true, index: i)),
          ),
        ),
      if (hidden.isNotEmpty) ...[
        const MenuSeparator(),
        const MenuHeader('Hidden'),
        for (final d in hidden) row(d, false),
      ],
      const MenuSeparator(),
      const MenuItem(
        key: ValueKey('settings-new-prop'),
        label: 'New property',
        icon: Ico.plus,
        intent: _NewPropertyIntent(),
      ),
    ]);
  }

  Widget _group(BuildContext context, ViewDef v) {
    final c = context.colors;
    final candidates = [for (final d in store.schema) if (propertyRegistry.of(d.kind)?.groupable ?? false) d];
    final cfg = v.cfg;
    return _col([
      menuBack(context, 'Group', const _SetSettingsPageIntent(_Page.main)),
      const MenuHeader('Group by'),
      for (final d in candidates)
        dbItem(context, d.name, propIcon(d),
            key: ValueKey('group-by-${d.name}'),
            trailing: v.groupBy == d.key ? Icon20(Ico.check, size: IconSize.sm, color: c.iconPrimary) : null,
            intent: _GroupByPropIntent(d.key)),
      if (store.groupDef != null) ...[
        const MenuSeparator(),
        dbItem(context, 'Hide empty groups', null,
            key: const ValueKey('group-hide-empty'),
            trailing: Toggle(on: cfg.hideEmptyGroups),
            intent: const _ToggleHideEmptyGroupsIntent()),
        dbItem(context, 'Color columns', null,
            key: const ValueKey('group-color'),
            trailing: Toggle(on: cfg.colorColumns),
            intent: const _ToggleColorColumnsIntent()),
        const MenuSeparator(),
        const MenuHeader('Groups'),
        for (final g in store.groups)
          dbItem(context, g.group.label.isEmpty ? 'No ${store.groupDef!.name}' : g.group.label, null,
              key: ValueKey('group-vis-${g.key}'),
              trailing: DbIcon(cfg.hiddenGroups.contains(g.key) ? DbIco.eyeOff : DbIco.eye,
                  size: IconSize.sm.px, color: cfg.hiddenGroups.contains(g.key) ? c.iconTertiary : c.iconSecondary),
              intent: _ToggleGroupVisibilityIntent(g.key)),
      ],
    ]);
  }

  Widget _agendaPage(BuildContext context) {
    final c = context.colors;
    final dates = store.schema.where((p) => p.kind == PropKind.date);
    return _col([
      menuBack(context, 'Show in Today', const _SetSettingsPageIntent(_Page.main)),
      for (final role in AgendaRole.values)
        dbItem(context, role == AgendaRole.auto ? agendaSettingsLabel(store.schema, const AgendaSettings(role: AgendaRole.auto)) : agendaRoleLabel(role), null,
          key: ValueKey('agenda-role-${role.name}'),
          trailing: _agenda.role == role ? Icon20(Ico.check, size: IconSize.sm, color: c.iconPrimary) : null,
          intent: _SetAgendaRoleIntent(role)),
      const MenuSeparator(),
      const MenuHeader('Date property'),
      dbItem(context, 'First date property', DbIco.date,
          key: const ValueKey('agenda-date-first'),
          trailing: _agenda.dateProp == null || !dates.any((p) => p.key == _agenda.dateProp)
              ? Icon20(Ico.check, size: IconSize.sm, color: c.iconPrimary) : null,
          intent: const _SetAgendaDateIntent(null)),
      for (final prop in dates)
        dbItem(context, prop.name, DbIco.date,
          key: ValueKey('agenda-date-${prop.key}'),
          trailing: _agenda.dateProp == prop.key ? Icon20(Ico.check, size: IconSize.sm, color: c.iconPrimary) : null,
          intent: _SetAgendaDateIntent(prop.key)),
      if (_agendaError != null) Padding(padding: const EdgeInsets.all(Space.sm), child: Text(_agendaError!, style: ts(context.type.uiSmall, c.inlineCodeText))),
    ]);
  }

  Widget _openIn(BuildContext context, ViewDef v) {
    final c = context.colors;
    final cur = v.cfg.openIn(v.kind);
    return _col([
      menuBack(context, 'Open pages in', const _SetSettingsPageIntent(_Page.main)),
      for (final (o, icon) in const [
        (OpenIn.sidePeek, DbIco.peekSide),
        (OpenIn.centerPeek, DbIco.peekCenter),
        (OpenIn.fullPage, DbIco.fullPage),
      ])
        dbItem(context, _openLabel(o), icon,
            key: ValueKey('open-in-${o.name}'),
            trailing: o == cur ? Icon20(Ico.check, size: IconSize.sm, color: c.iconPrimary) : null,
            intent: _SetOpenInIntent(o)),
    ]);
  }
}

class _TabLayoutIntent extends ValueIntent {
  const _TabLayoutIntent(this.kind);
  final ViewKind kind;
  @override
  List<Object?> get props => [kind];
}

class _EditViewFromTabIntent extends Intent {
  const _EditViewFromTabIntent();
}

class _DuplicateViewFromTabIntent extends Intent {
  const _DuplicateViewFromTabIntent();
}

class _DeleteViewFromTabIntent extends Intent {
  const _DeleteViewFromTabIntent();
}

class _SetSettingsPageIntent extends ValueIntent {
  const _SetSettingsPageIntent(this.page);
  final _Page page;
  @override
  List<Object?> get props => [page];
}

class _OpenFilterFromSettingsIntent extends Intent {
  const _OpenFilterFromSettingsIntent();
}

class _OpenSortFromSettingsIntent extends Intent {
  const _OpenSortFromSettingsIntent();
}

class _DuplicateViewIntent extends Intent {
  const _DuplicateViewIntent();
}

class _DeleteViewIntent extends Intent {
  const _DeleteViewIntent();
}

class _RunViewOptionIntent extends ValueIntent {
  const _RunViewOptionIntent(this.option);
  final ViewOption option;
  @override
  List<Object?> get props => [option.label];
}

class _PropertyRowIntent extends ValueIntent {
  const _PropertyRowIntent(this.propKey);
  final String propKey;
  @override
  List<Object?> get props => [propKey];
}

class _NewPropertyIntent extends Intent {
  const _NewPropertyIntent();
}

class _GroupByPropIntent extends ValueIntent {
  const _GroupByPropIntent(this.propKey);
  final String propKey;
  @override
  List<Object?> get props => [propKey];
}

class _ToggleHideEmptyGroupsIntent extends Intent {
  const _ToggleHideEmptyGroupsIntent();
}

class _ToggleColorColumnsIntent extends Intent {
  const _ToggleColorColumnsIntent();
}

class _ToggleGroupVisibilityIntent extends ValueIntent {
  const _ToggleGroupVisibilityIntent(this.groupKey);
  final String groupKey;
  @override
  List<Object?> get props => [groupKey];
}

class _SetAgendaRoleIntent extends ValueIntent {
  const _SetAgendaRoleIntent(this.role);
  final AgendaRole role;
  @override
  List<Object?> get props => [role];
}

class _SetAgendaDateIntent extends ValueIntent {
  const _SetAgendaDateIntent(this.propKey);
  final String? propKey;
  @override
  List<Object?> get props => [propKey];
}

class _SetOpenInIntent extends ValueIntent {
  const _SetOpenInIntent(this.openIn);
  final OpenIn openIn;
  @override
  List<Object?> get props => [openIn];
}
