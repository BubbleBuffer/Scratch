// The property menu (click a column header or a property row's name):
// rename, "Edit property" (type, format, options), filter, sort, group,
// freeze, hide, wrap, insert left or right, duplicate, delete. Also the
// property type picker ("Basic" and "Advanced" types, searchable).

import 'dart:async';

import 'package:bb_ui/bb_ui.dart' show showToast;
import 'package:flutter/widgets.dart';

import '../../core/models.dart' hide StatusGroup;
import 'properties/date.dart';
import 'properties/formula.dart';
import 'properties/number.dart';
import 'properties/rollup.dart';
import '../../registry/property_registry.dart';
import '../../state/collection_store.dart';
import '../../ui/ui.dart';
import '../../ui/database/config.dart';
import 'controller.dart';
import '../../ui/database/db_icons.dart';
import '../../ui/database/db_tokens.dart';
import 'editors/option_picker.dart';
import 'filter_editor.dart';
import '../../ui/database/values.dart';
import '../../ui/database/widgets.dart';

/// The icon of property [d] (the title when null).
DbIco propIcon(PropDef? d) => d == null ? DbIco.title : (propertyRegistry.of(d.kind)?.icon ?? DbIco.text);

String propTypeLabel(PropKind k) => propertyRegistry.of(k)?.label ?? CollectionStore.defaultPropName(k);

/// Shows the type picker under [rect]; completes with the chosen type.
Future<PropKind?> pickPropertyType(BuildContext context, Rect rect, {PropKind? current}) =>
    showPanel<PropKind>(context, rect, (ctx) => TypePicker(current: current, onPick: (k) => Navigator.of(ctx).pop(k)), width: 290);

class TypePicker extends StatefulWidget {
  const TypePicker({super.key, required this.onPick, this.current});
  final ValueChanged<PropKind> onPick;
  final PropKind? current;

  @override
  State<TypePicker> createState() => _TypePickerState();
}

class _TypePickerState extends State<TypePicker> {
  String q = '';

  @override
  Widget build(BuildContext context) {
    final types = [for (final t in propertyRegistry.all) if (q.isEmpty || t.label.toLowerCase().contains(q)) t];
    Widget item(PropertyType t) => dbItem(context, t.label, t.icon,
        key: ValueKey('type-${t.kind.name}'),
        selected: t.kind == widget.current,
        trailing: t.kind == widget.current ? Icon20(Ico.check, size: IconSize.sm, color: context.colors.iconPrimary) : null,
        intent: _PickTypeIntent(t.kind));
    final basic = [for (final t in types) if (!t.advanced) item(t)];
    final adv = [for (final t in types) if (t.advanced) item(t)];
    return Actions(
      actions: {
        _PickTypeIntent: IntentAction<_PickTypeIntent>((i, _) => widget.onPick(i.kind)),
      },
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Field(
          key: const ValueKey('type-search'),
          placeholder: 'Search for a property type…',
          autofocus: !context.touch,
          onChanged: (s) => setState(() => q = s.trim().toLowerCase()),
        ),
        const Gap(Space.xxs),
        Flexible(
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (basic.isNotEmpty) ...[const MenuHeader('Basic'), ...basic],
              if (adv.isNotEmpty) ...[const MenuHeader('Advanced'), ...adv],
            ]),
          ),
        ),
      ]),
    );
  }
}

/// Opens the menu of property [def] (null: the title) from [anchor].
/// [inPage]: opened from a row page's property list (no view options;
/// the property's visibility on pages instead).
Future<void> showPropertyMenu(BuildContext anchor, DbController ctl, PropDef? def, {bool editing = false, bool inPage = false}) =>
    showPanel<void>(anchor, globalRectOf(anchor),
        (ctx) => PropertyMenu(ctl: ctl, def: def, editing: editing, anchor: anchor, inPage: inPage),
        width: 290);

/// The toast after a property was deleted or retyped.
void _offerUndo(BuildContext context, CollectionStore store, String title, SchemaChange change) {
  late final ToastHandle toast;
  toast = showToast(
    context,
    builder: (_, progress) => ToastCard(
      title: title,
      message: change.lost == 0
          ? null
          : '${change.lost} ${change.lost == 1 ? 'value' : 'values'} could not be converted',
      progress: progress,
      content: Button.quiet(
        label: 'Undo',
        key: const ValueKey('schema-undo'),
        intent: Run(() {
          toast.dismiss();
          unawaited(store.undoSchema(change.undo));
        }),
      ),
    ),
  );
}

enum _Page { main, edit, type, numberFormat, dateFormat, statusGroup }

class PropertyMenu extends StatefulWidget {
  const PropertyMenu(
      {super.key, required this.ctl, required this.def, this.editing = false, required this.anchor, this.inPage = false});
  final DbController ctl;
  final bool inPage;
  final PropDef? def;
  final bool editing;
  final BuildContext anchor;

  @override
  State<PropertyMenu> createState() => _PropertyMenuState();
}

class _PropertyMenuState extends State<PropertyMenu> {
  late PropDef? def = widget.def;
  late _Page page = widget.editing ? _Page.edit : _Page.main;
  late final _name = TextEditingController(text: widget.def?.name ?? 'Name');

  CollectionStore get store => widget.ctl.store;
  ViewDef? get view => store.view;

  @override
  void dispose() {
    _rename();
    _name.dispose();
    super.dispose();
  }

  void _rename() {
    final d = def;
    final n = _name.text.trim();
    if (d == null || n.isEmpty || n == d.name) return;
    def = d.copyWith(name: n);
    store.updateProperty(def!);
  }

  Future<void> _save(PropDef d) async {
    setState(() => def = d);
    final saved = await store.updateProperty(d);
    if (mounted) setState(() => def = saved);
  }

  void _close() => Navigator.of(context).maybePop();

  String get _key => def?.key ?? BuiltinKeys.title;

  Future<void> _sort(bool desc) async {
    final v = view;
    if (v == null) return;
    final sorts = [SortSpec(prop: _key, descending: desc), for (final s in v.sorts) if (s.prop != _key) s];
    _close();
    await store.updateView(v.copyWith(sorts: sorts));
  }

  Future<void> _hide() async {
    final v = view;
    if (v == null || def == null) return;
    _close();
    await store.updateView(v.copyWith(visibleProps: [...v.visibleProps]..remove(def!.key)));
  }

  Future<void> _insert(bool right) async {
    final v = view;
    if (v == null) return;
    final i = def == null ? 0 : v.visibleProps.indexOf(def!.key) + (right ? 1 : 0);
    final anchor = widget.anchor;
    _close();
    final kind = await pickPropertyType(anchor, globalRectOf(anchor));
    if (kind == null) return;
    await store.addProperty(kind, inView: v, index: i);
  }

  @override
  Widget build(BuildContext context) {
    final child = switch (page) {
      _Page.main => _main(context),
      _Page.edit => _edit(context),
      _Page.type => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          menuBack(context, 'Type', const _SetPropPageIntent(_Page.edit)),
          Flexible(
            child: TypePicker(
              current: def?.kind,
              onPick: (k) async {
                final d = def;
                if (d == null) return;
                setState(() => page = _Page.edit);
                if (k == d.kind) return;
                final toasts = Navigator.of(context, rootNavigator: true);
                final (saved, change) = await store.changeType(d, k);
                if (toasts.mounted) _offerUndo(toasts.context, store, 'Type changed', change);
                if (mounted) setState(() => def = saved);
              },
            ),
          ),
        ]),
      _Page.numberFormat => _choices(context, 'Number format', numberFormats, def!.cfg.numberFormat, (id) {
          final c = def!.cfg..numberFormat = id;
          _save(def!.copyWith(config: c.encode()));
        }),
      _Page.dateFormat => _choices(context, 'Date format', dateFormats, def!.cfg.dateFormat, (id) {
          final c = def!.cfg..dateFormat = id;
          _save(def!.copyWith(config: c.encode()));
        }),
      _Page.statusGroup => const SizedBox.shrink(),
    };
    return Actions(
      actions: {
        _SetPropPageIntent: IntentAction<_SetPropPageIntent>(
          (i, _) => setState(() => page = i.page),
          enabled: (i) => !(i.page == _Page.type && (def?.isTime ?? false)),
        ),
        _FilterByPropIntent: IntentAction<_FilterByPropIntent>((_, _) {
          final a = widget.anchor;
          _close();
          addFilterFor(a, store, _key);
        }),
        _SortPropIntent: IntentAction<_SortPropIntent>((i, _) => _sort(i.desc)),
        _GroupByThisPropIntent: IntentAction<_GroupByThisPropIntent>((_, _) {
          final d = def;
          final v = view;
          if (d == null || v == null) return;
          _close();
          store.updateView(v.copyWith(groupBy: d.key));
        }),
        _FreezePropIntent: IntentAction<_FreezePropIntent>((_, _) {
          final d = def;
          final v = view;
          if (v == null) return;
          _close();
          store.updateConfig(v, (c) => c.frozen = _frozenHere(v) ? 0 : (d == null ? 0 : v.visibleProps.indexOf(d.key) + 1));
        }),
        _HidePropIntent: IntentAction<_HidePropIntent>((_, _) => _hide()),
        _WrapPropIntent: IntentAction<_WrapPropIntent>((_, _) {
          final v = view;
          if (v == null) return;
          final wrapped = v.cfg.wrap || v.cfg.wrapped.contains(_key);
          _close();
          store.updateConfig(v, (c) {
            final w = c.wrapped;
            wrapped ? w.remove(_key) : w.add(_key);
            if (c.wrap && wrapped) c.wrap = false;
            c.wrapped = w;
          });
        }),
        _InsertPropIntent: IntentAction<_InsertPropIntent>((i, _) => _insert(i.right)),
        _DuplicatePropIntent: IntentAction<_DuplicatePropIntent>((i, _) {
          final d = def;
          if (d == null) return;
          _close();
          store.duplicateProperty(d, inView: (i.honorInPage && widget.inPage) ? null : view);
        }),
        _DeletePropIntent: IntentAction<_DeletePropIntent>((_, _) async {
          final d = def;
          if (d == null) return;
          final toasts = Navigator.of(context, rootNavigator: true);
          final s = store;
          _close();
          final change = await s.deleteProperty(d.key);
          if (toasts.mounted) _offerUndo(toasts.context, s, 'Property deleted', change);
        }),
        _SetVisibilityIntent: IntentAction<_SetVisibilityIntent>((i, _) {
          final d = def;
          if (d == null) return;
          final c = d.cfg..visibility = i.visibility;
          _save(d.copyWith(config: c.encode()));
        }),
        _AddOptionIntent: IntentAction<_AddOptionIntent>((_, _) {
          final d = def;
          if (d == null) return;
          _save(d.copyWith(options: [
            ...d.options,
            SelectOption(id: '', name: _newOptionName(d), color: nextOptionColor(d.options)),
          ]));
        }),
      },
      child: child,
    );
  }

  Widget _choices(BuildContext context, String title, List<(String, String)> items, String current, ValueChanged<String> pick) =>
      Actions(
        actions: {
          _PickChoiceIntent: IntentAction<_PickChoiceIntent>((i, _) {
            pick(i.id);
            setState(() => page = _Page.edit);
          }),
        },
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          menuBack(context, title, const _SetPropPageIntent(_Page.edit)),
          for (final (id, label) in items)
            MenuItem(
              key: ValueKey('choice-$id'),
              label: label,
              trailing: id == current ? Icon20(Ico.check, size: IconSize.sm, color: context.colors.iconPrimary) : null,
              intent: _PickChoiceIntent(id),
            ),
        ]),
      );

  Widget _nameRow(BuildContext context) => Row(children: [
        Container(
          width: ControlSize.sm.height,
          height: ControlSize.sm.height,
          decoration: BlockDecoration(border: Border.all(color: context.colors.borderTranslucent), borderRadius: BorderRadius.circular(Radii.md)),
          child: Center(child: DbIcon(propIcon(def), size: IconSize.sm.px, color: context.colors.iconSecondary)),
        ),
        const Gap(Space.xs),
        Expanded(
          child: def == null
              ? Text('Name', style: ts(context.type.ui, context.colors.textPrimary, weight: Weight.regular))
              : Field(key: const ValueKey('prop-name'), controller: _name, onSubmitted: (_) => _close()),
        ),
      ]);

  Widget _main(BuildContext context) {
    final d = def;
    final v = view;
    final type = d == null ? null : propertyRegistry.of(d.kind);
    final table = v?.kind == ViewKind.table;
    final board = v?.kind == ViewKind.board;
    final wrapped = v != null && (v.cfg.wrap || v.cfg.wrapped.contains(_key));
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _nameRow(context),
      const Gap(Space.xxs),
      if (d != null)
        dbItem(context, 'Edit property', DbIco.sliders,
            key: const ValueKey('prop-edit'), intent: const _SetPropPageIntent(_Page.edit)),
      if (widget.inPage && d != null) ...[
        const MenuSeparator(),
        const MenuHeader('Property visibility'),
        for (final pv in PropVisibility.values)
          MenuItem(
            key: ValueKey('vis-${pv.name}'),
            label: pv.label,
            leading: DbIcon(pv == PropVisibility.hidden ? DbIco.eyeOff : DbIco.eye, size: IconSize.lg.px, color: context.colors.iconPrimary),
            trailing: d.cfg.visibility == pv ? Icon20(Ico.check, size: IconSize.sm, color: context.colors.iconPrimary) : null,
            intent: _SetVisibilityIntent(pv),
          ),
      ],
      if (!widget.inPage) ...[
      const MenuSeparator(),
      dbItem(context, 'Filter', DbIco.filter, key: const ValueKey('prop-filter'), intent: const _FilterByPropIntent()),
      dbItem(context, 'Sort ascending', DbIco.sort, key: const ValueKey('prop-sort-asc'), intent: const _SortPropIntent(false)),
      dbItem(context, 'Sort descending', DbIco.sort, key: const ValueKey('prop-sort-desc'), intent: const _SortPropIntent(true)),
      if (board && d != null && (type?.groupable ?? false))
        dbItem(context, 'Group', DbIco.group, key: const ValueKey('prop-group'), intent: const _GroupByThisPropIntent()),
      if (table && v != null) ...[
        dbItem(context, v.cfg.frozen > 0 && _frozenHere(v) ? 'Unfreeze columns' : 'Freeze up to column', DbIco.pin,
            key: const ValueKey('prop-freeze'), intent: const _FreezePropIntent()),
      ],
      if (d != null) dbItem(context, 'Hide', DbIco.eyeOff, key: const ValueKey('prop-hide'), intent: const _HidePropIntent()),
      if (table && v != null)
        dbItem(context, wrapped ? 'Unwrap text' : 'Wrap text', DbIco.wrap, key: const ValueKey('prop-wrap'), intent: const _WrapPropIntent()),
      if (table) ...[
        if (d != null) dbItem(context, 'Insert left', DbIco.insertLeft, key: const ValueKey('prop-insert-left'), intent: const _InsertPropIntent(false)),
        dbItem(context, 'Insert right', DbIco.insertRight, key: const ValueKey('prop-insert-right'), intent: const _InsertPropIntent(true)),
      ],
      ],
      if (d != null) ...[
        const MenuSeparator(),
        dbItem(context, 'Duplicate property', null, ico: Ico.duplicate, key: const ValueKey('prop-duplicate'), intent: const _DuplicatePropIntent(true)),
        dbItem(context, 'Delete property', null, ico: Ico.trash, danger: true, key: const ValueKey('prop-delete'), intent: const _DeletePropIntent()),
      ],
    ]);
  }

  bool _frozenHere(ViewDef v) {
    final i = def == null ? 0 : v.visibleProps.indexOf(def!.key) + 1;
    return v.cfg.frozen == i && i > 0;
  }

  Widget _edit(BuildContext context) {
    final d = def;
    if (d == null) return _main(context);
    final c = context.colors;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      menuBack(context, 'Edit property', const _SetPropPageIntent(_Page.main)),
      _nameRow(context),
      const Gap(Space.xxs),
      dbItem(context, 'Type', null,
          ico: Ico.turnInto,
          key: const ValueKey('prop-type'),
          trailing: menuValue(context, propTypeLabel(d.kind)),
          intent: const _SetPropPageIntent(_Page.type)),
      if (d.kind == PropKind.number)
        dbItem(context, 'Number format', DbIco.number,
            key: const ValueKey('prop-number-format'),
            trailing: menuValue(context, numberFormats.firstWhere((f) => f.$1 == d.cfg.numberFormat, orElse: () => numberFormats.first).$2),
            intent: const _SetPropPageIntent(_Page.numberFormat)),
      if (d.kind == PropKind.formula) formulaSettings(context, store, d, _save),
      if (d.kind == PropKind.rollup) rollupSettings(context, store, d, _save),
      if (d.kind == PropKind.date || d.isTime)
        dbItem(context, 'Date format', DbIco.date,
            key: const ValueKey('prop-date-format'),
            trailing: menuValue(context, dateFormats.firstWhere((f) => f.$1 == d.cfg.dateFormat, orElse: () => dateFormats.first).$2),
            intent: const _SetPropPageIntent(_Page.dateFormat)),
      if (d.hasOptions) ...[
        const MenuSeparator(),
        Row(children: [
          const Expanded(child: MenuHeader('Options')),
          const Button.icon(Ico.plus,
              key: ValueKey('prop-add-option'),
              size: ControlSize.xs,
              glyph: IconSize.sm,
              semanticLabel: 'Add an option',
              intent: _AddOptionIntent()),
        ]),
        if (d.kind == PropKind.status)
          for (final g in StatusGroup.values) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.sm, Space.xxs, Space.sm, Space.hair),
              child: Text(g.label, style: ts(context.type.uiSmall, c.textSecondary)),
            ),
            for (final o in d.options)
              if (statusGroupOf(d, o.id) == g) _optionRow(context, d, o),
          ]
        else
          ReorderableList(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: d.options.length,
            onReorderItem: (from, to) {
              final list = [...d.options];
              final o = list.removeAt(from);
              list.insert(to.clamp(0, list.length), o);
              _save(d.copyWith(options: list));
            },
            itemBuilder: (context, i) => KeyedSubtree(
              key: ValueKey('edit-opt-${d.options[i].id}'),
              child: Row(children: [
                ReorderableDragStartListener(
                  index: i,
                  child: SizedBox(width: IconSize.md.px, height: ControlSize.sm.height, child: Icon20(Ico.grip, size: IconSize.xs, color: c.iconTertiary)),
                ),
                Expanded(child: _optionRow(context, d, d.options[i])),
              ]),
            ),
          ),
      ],
      const MenuSeparator(),
      dbItem(context, 'Duplicate property', null, ico: Ico.duplicate, intent: const _DuplicatePropIntent(false)),
      dbItem(context, 'Delete property', null, ico: Ico.trash, danger: true, key: const ValueKey('edit-delete'), intent: const _DeletePropIntent()),
    ]);
  }

  static String _newOptionName(PropDef d) {
    var i = d.options.length + 1;
    while (d.options.any((o) => o.name == 'Option $i')) {
      i++;
    }
    return 'Option $i';
  }

  Widget _optionRow(BuildContext context, PropDef d, SelectOption o) => Builder(
        builder: (row) => Hover(
          key: ValueKey('edit-option-${o.name}'),
          onTap: () => editOptionOf(context, globalRectOf(row), d, o, (nd) async {
            await _save(nd);
            return def!;
          }),
          radius: Radii.md,
          padding: const EdgeInsets.symmetric(horizontal: Space.xs),
          child: SizedBox(
            height: context.metrics.row.height,
            child: Row(children: [
              Expanded(
                child: Align(alignment: Alignment.centerLeft, child: Pill(o.name, color: o.color, status: d.kind == PropKind.status,
                  group: d.kind == PropKind.status
                      ? statusGroupOf(d, o.id)
                      : null)),
              ),
              if (d.kind == PropKind.status)
                Text(colorLabel(o.color), style: ts(context.type.uiSmall, context.colors.textTertiary, weight: Weight.regular)),
              Icon20(Ico.chevronRight, size: IconSize.xs, color: context.colors.iconTertiary),
            ]),
          ),
        ),
      );
}

class _PickChoiceIntent extends ValueIntent {
  const _PickChoiceIntent(this.id);
  final String id;
  @override
  List<Object?> get props => [id];
}

class _SetVisibilityIntent extends ValueIntent {
  const _SetVisibilityIntent(this.visibility);
  final PropVisibility visibility;
  @override
  List<Object?> get props => [visibility];
}

class _AddOptionIntent extends Intent {
  const _AddOptionIntent();
}

class _PickTypeIntent extends ValueIntent {
  const _PickTypeIntent(this.kind);
  final PropKind kind;
  @override
  List<Object?> get props => [kind];
}

class _SetPropPageIntent extends ValueIntent {
  const _SetPropPageIntent(this.page);
  final _Page page;
  @override
  List<Object?> get props => [page];
}

class _FilterByPropIntent extends Intent {
  const _FilterByPropIntent();
}

class _SortPropIntent extends ValueIntent {
  const _SortPropIntent(this.desc);
  final bool desc;
  @override
  List<Object?> get props => [desc];
}

class _GroupByThisPropIntent extends Intent {
  const _GroupByThisPropIntent();
}

class _FreezePropIntent extends Intent {
  const _FreezePropIntent();
}

class _HidePropIntent extends Intent {
  const _HidePropIntent();
}

class _WrapPropIntent extends Intent {
  const _WrapPropIntent();
}

class _InsertPropIntent extends ValueIntent {
  const _InsertPropIntent(this.right);
  final bool right;
  @override
  List<Object?> get props => [right];
}

class _DuplicatePropIntent extends ValueIntent {
  const _DuplicatePropIntent(this.honorInPage);
  final bool honorInPage;
  @override
  List<Object?> get props => [honorInPage];
}

class _DeletePropIntent extends Intent {
  const _DeletePropIntent();
}
