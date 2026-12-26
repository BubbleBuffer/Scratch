// Editor menus: the `/` menu, the desktop selection toolbar, the mobile
// keyboard toolbar, the desktop block menu, the mobile block sheet and the
// link box. Built from the UI kit; block kinds come from the registry.

import 'package:flutter/widgets.dart';

import '../core/models.dart';
import '../registry/block_registry.dart';
import '../ui/icon_x.dart';
import '../ui/ui.dart';
import '../features/ai/ask_ai.dart' show AiMark;
import 'color_menu.dart';

/// A block type's icon: its [Ico], or its short text ("H1").
class KindIcon extends StatelessWidget {
  const KindIcon(this.type, {super.key, this.size, this.color});
  final BlockType type;

  /// The icon's box; [IconSize.lg] by default.
  final double? size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final size = this.size ?? IconSize.lg.px;
    final col = color ?? context.colors.iconPrimary;
    final ico = type.icon;
    if (ico != null) return icoAt(ico, size, col);
    final ix = type.iconX;
    if (ix != null) return IconX(ix, size: size, color: col);
    final t = type.iconText ?? '?';
    // "▸H1" (toggle headings): a small triangle before the level.
    final toggle = t.startsWith('▸');
    return SizedBox(
      width: size,
      height: size,
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (toggle) IconX(Ix.triangle, size: size * LetterMark.triangle, color: col),
            Text(toggle ? t.substring(1) : t,
                maxLines: 1, softWrap: false, style: letterMarkStyle(size, col, toggle: toggle)),
          ]),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// `/` menu

class SlashMenu extends StatelessWidget {
  const SlashMenu({
    super.key,
    required this.types,
    required this.active,
    required this.onPick,
    required this.onHover,
    this.title = 'Basic blocks',
    this.maxHeight = EditorMenu.slashHeight,
    this.grouped = true,
  });
  final List<BlockType> types;

  /// Group headers ("Basic blocks", "Media", "Advanced") instead of [title].
  final bool grouped;
  final int active;
  final ValueChanged<String> onPick;
  final ValueChanged<int> onHover;
  final String title;
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final ty = context.type;
    return Actions(
      actions: {
        _PickSlashKindIntent: IntentAction<_PickSlashKindIntent>(
          (intent, _) => onPick(intent.kind),
        ),
      },
      child: MenuSurface(
        width: context.sizeClass.isCompact ? null : EditorMenu.width,
        padding: const EdgeInsets.all(Space.xs),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight - Space.md),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (types.isEmpty || !grouped) MenuHeader(types.isEmpty ? 'No results' : title),
                for (var i = 0; i < types.length; i++) ...[
                  if (grouped && (i == 0 || types[i - 1].group != types[i].group)) ...[
                    if (i > 0) const MenuSeparator(),
                    MenuHeader(types[i].group),
                  ],
                  MenuItem(
                    key: ValueKey('slash-${types[i].kind}'),
                    label: types[i].menuLabel,
                    leading: KindIcon(types[i], size: context.metrics.icon.px),
                    selected: i == active,
                    intent: _PickSlashKindIntent(types[i].kind),
                    onHover: () => onHover(i),
                    trailing: Text(types[i].shortcut, style: ts(ty.uiSmall, c.textTertiary, weight: Weight.regular)),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Selection toolbar (desktop)

class SelectionToolbar extends StatelessWidget {
  const SelectionToolbar({
    super.key,
    required this.kind,
    required this.active,
    required this.onMark,
    required this.onLink,
    required this.onTurnInto,
    this.onColor,
    this.onAskAgent,
    this.onAskAi,
  });
  final String kind;
  final Set<BMarkKind> active;
  final ValueChanged<BMarkKind> onMark;
  final VoidCallback onLink;
  final VoidCallback onTurnInto;
  final VoidCallback? onAskAgent;

  /// Ask AI about the selection (its answer goes after the block).
  final VoidCallback? onAskAi;

  /// Opens the colour menu under the given anchor.
  final ValueChanged<BuildContext>? onColor;

  static const height = EditorToolbar.selection;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget glyph(String s, BMarkKind k, {FontStyle? style, TextDecoration? deco, Weight weight = Weight.strong}) {
      final on = active.contains(k);
      return Hover(
        key: ValueKey('fmt-${k.name}'),
        onTap: () => onMark(k),
        radius: Radii.sm,
        child: SizedBox(
          width: ControlSize.sm.height,
          height: ControlSize.sm.height,
          child: Center(
            child: Text(s,
                style: ts(context.type.ui, on ? c.accentInk : c.iconPrimary, weight: weight)
                    .copyWith(fontStyle: style, decoration: deco, decorationColor: on ? c.accentInk : c.iconPrimary)),
          ),
        ),
      );
    }

    return Actions(
      actions: {
        _SelectionLinkIntent: IntentAction<_SelectionLinkIntent>((_, _) => onLink()),
        _SelectionAskAgentIntent: IntentAction<_SelectionAskAgentIntent>(
          (_, _) => onAskAgent?.call(),
          enabled: (_) => onAskAgent != null,
        ),
      },
      child: Container(
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: Space.xxs),
        decoration: BlockDecoration(
          color: c.bgElevated,
          borderRadius: BorderRadius.circular(Radii.lg),
          boxShadow: c.shadowHover,
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Hover(
            key: const ValueKey('fmt-turn-into'),
            onTap: onTurnInto,
            radius: Radii.sm,
            padding: const EdgeInsets.symmetric(horizontal: Space.xs),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: ControlSize.sm.height),
              child: Row(children: [
                Text(blockRegistry.of(kind).label, style: ts(TypeScale.pointer.ui, c.textPrimary)),
                const Gap(Space.xxs),
                Icon20(Ico.chevronDown, size: IconSize.xs, color: c.iconTertiary),
              ]),
            ),
          ),
          const VLine(),
          Button.icon(Ico.link,
              key: const ValueKey('fmt-link'),
              intent: const _SelectionLinkIntent(),
              glyph: IconSize.sm,
              radius: Radii.sm,
              semanticLabel: active.contains(BMarkKind.link) ? 'Edit link' : 'Add link',
              color: active.contains(BMarkKind.link) ? c.accent : c.iconPrimary),
          const VLine(),
          glyph('B', BMarkKind.bold, weight: Weight.strong),
          glyph('i', BMarkKind.italic, style: FontStyle.italic, weight: Weight.regular),
          glyph('U', BMarkKind.underline, deco: TextDecoration.underline, weight: Weight.regular),
          glyph('S', BMarkKind.strike, deco: TextDecoration.lineThrough, weight: Weight.regular),
          Semantics(
            button: true,
            label: 'Code',
            child: AppTooltip(
              label: 'Code',
              child: Hover(
                key: const ValueKey('fmt-code'),
                onTap: () => onMark(BMarkKind.code),
                radius: Radii.sm,
                child: SizedBox(
                  width: ControlSize.sm.height,
                  height: ControlSize.sm.height,
                  child: Center(
                      child: Icon20(Ico.code,
                          size: IconSize.sm, color: active.contains(BMarkKind.code) ? c.accent : c.iconPrimary)),
                ),
              ),
            ),
          ),
          if (onColor != null) ...[
            const VLine(),
            Builder(
              builder: (anchor) => Hover(
                key: const ValueKey('fmt-color'),
                onTap: () => onColor!(anchor),
                radius: Radii.sm,
                padding: const EdgeInsets.symmetric(horizontal: Space.xxs),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: ControlSize.sm.height),
                  child: Row(children: [
                    Text('A',
                        style: ts(context.type.ui, c.iconPrimary)
                            .copyWith(decoration: TextDecoration.underline, decorationColor: c.iconPrimary)),
                    const Gap(Space.hair),
                    Icon20(Ico.chevronDown, size: IconSize.xs, color: c.iconTertiary),
                  ]),
                ),
              ),
            ),
          ],
          if (onAskAgent != null || onAskAi != null) const VLine(),
          if (onAskAi != null)
            AppTooltip(
              label: 'Ask AI',
              child: Semantics(
                button: true,
                label: 'Ask AI',
                child: Hover(
                  key: const ValueKey('fmt-ask-ai'),
                  onTap: onAskAi,
                  radius: Radii.sm,
                  child: SizedBox(width: ControlSize.sm.height, height: ControlSize.sm.height, child: Center(child: AiMark(size: IconSize.sm.px))),
                ),
              ),
            ),
          if (onAskAgent != null)
            Button.icon(Ico.comment,
                key: const ValueKey('fmt-ask-agent'),
                intent: const _SelectionAskAgentIntent(),
                glyph: IconSize.sm,
                radius: Radii.sm,
                semanticLabel: 'Ask agent'),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Keyboard toolbar (mobile)

/// Which row of the keyboard toolbar shows.
enum KbMode { main, format, more }

/// The bar above the soft keyboard. Each row fits a 375px screen without
/// scrolling: eight 40px buttons, a divider and the 44px hide button.
class KeyboardToolbar extends StatelessWidget {
  const KeyboardToolbar({
    super.key,
    required this.mode,
    required this.active,
    required this.kind,
    required this.canUndo,
    required this.canRedo,
    required this.onAdd,
    required this.onMode,
    required this.onTurnInto,
    required this.onKind,
    required this.onIndent,
    required this.onOutdent,
    required this.onUndo,
    required this.onRedo,
    required this.onHide,
    required this.onMark,
    required this.onLink,
    required this.onMention,
    required this.onColor,
    required this.onBlockMenu,
  });
  final KbMode mode;
  final Set<BMarkKind> active;
  final String kind;
  final bool canUndo, canRedo;
  final VoidCallback onAdd, onTurnInto, onIndent, onOutdent, onUndo, onRedo, onHide, onLink, onMention, onColor;

  /// Opens the block sheet for the focused block (long press selects text).
  final VoidCallback onBlockMenu;
  final ValueChanged<KbMode> onMode;
  final ValueChanged<String> onKind;
  final ValueChanged<BMarkKind> onMark;

  static const button = EditorToolbar.keyButton;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    // [tip] is the label of an icon-only box; text boxes pass none.
    Widget box(String key, Widget child, VoidCallback? onTap, {bool on = false, String? tip}) {
      final hover = Hover(
        key: ValueKey('kb-$key'),
        onTap: onTap,
        selected: on,
        selectedColor: c.bgPressed,
        radius: Radii.md,
        child: SizedBox(width: button, height: Layout.keyboardToolbarHeight, child: Center(child: child)),
      );
      if (tip == null) return hover;
      return Semantics(button: true, label: tip, child: AppTooltip(label: tip, child: hover));
    }

    Widget btn(Ico i, VoidCallback? onTap, String key, {bool on = false, String? tip}) => box(
        key, Icon20(i, size: IconSize.xl, color: onTap == null ? c.textDisabled : c.iconSecondary), onTap, on: on, tip: tip);
    Widget btnX(Ix i, VoidCallback? onTap, String key, {bool on = false, String? tip}) => box(
        key, IconX(i, size: IconSize.xl.px, color: onTap == null ? c.textDisabled : c.iconSecondary), onTap, on: on, tip: tip);
    Widget glyph(String s, BMarkKind k, {FontStyle? style, TextDecoration? deco, Weight weight = Weight.strong}) {
      final on = active.contains(k);
      return box(
        k.name,
        Text(s,
            style: ts(TypeScale.touch.h3, on ? c.textPrimary : c.iconSecondary, weight: weight)
                .copyWith(fontStyle: style, decoration: deco, decorationColor: c.iconSecondary)),
        () => onMark(k),
        on: on,
      );
    }

    final items = switch (mode) {
      KbMode.format => <Widget>[
          btn(Ico.chevronLeft, () => onMode(KbMode.main), 'back', tip: 'Back'),
          glyph('B', BMarkKind.bold, weight: Weight.strong),
          glyph('i', BMarkKind.italic, style: FontStyle.italic, weight: Weight.regular),
          glyph('U', BMarkKind.underline, deco: TextDecoration.underline, weight: Weight.regular),
          glyph('S', BMarkKind.strike, deco: TextDecoration.lineThrough, weight: Weight.regular),
          btn(Ico.code, () => onMark(BMarkKind.code), 'code', on: active.contains(BMarkKind.code), tip: 'Code'),
          btn(Ico.link, onLink, 'link',
              on: active.contains(BMarkKind.link), tip: active.contains(BMarkKind.link) ? 'Edit link' : 'Add link'),
          btnX(Ix.color, onColor, 'color', tip: 'Text color'),
        ],
      KbMode.more => <Widget>[
          btn(Ico.chevronLeft, () => onMode(KbMode.main), 'back', tip: 'Back'),
          btn(Ico.indent, onIndent, 'indent', tip: 'Indent'),
          btn(Ico.outdent, onOutdent, 'outdent', tip: 'Outdent'),
          btn(Ico.numbers, () => onKind(Kinds.numbered), 'numbers',
              on: kind == Kinds.numbered, tip: 'Numbered list'),
          btnX(Ix.triangle, () => onKind(Kinds.toggle), 'toggle', on: kind == Kinds.toggle, tip: 'Toggle list'),
          btn(Ico.quote, () => onKind(Kinds.quote), 'quote', on: kind == Kinds.quote, tip: 'Quote'),
          btnX(Ix.mention, onMention, 'mention', tip: 'Mention'),
          btn(Ico.grip, onBlockMenu, 'block-menu', tip: 'Block actions'),
        ],
      KbMode.main => <Widget>[
          btn(Ico.plus, onAdd, 'add', tip: 'Add block'),
          box('format', Text('Aa', style: ts(context.type.body, c.iconSecondary, weight: Weight.strong)), () => onMode(KbMode.format)),
          btn(Ico.turnInto, onTurnInto, 'turn-into', tip: 'Turn into'),
          btn(Ico.todo, () => onKind(Kinds.todo), 'todo', on: kind == Kinds.todo, tip: 'To-do list'),
          btn(Ico.bullets, () => onKind(Kinds.bulleted), 'bullets', on: kind == Kinds.bulleted, tip: 'Bulleted list'),
          btn(Ico.undo, canUndo ? onUndo : null, 'undo', tip: 'Undo'),
          btnX(Ix.redo, canRedo ? onRedo : null, 'redo', tip: 'Redo'),
          btn(Ico.more, () => onMode(KbMode.more), 'more', tip: 'More'),
        ],
    };

    return Actions(
      actions: {
        _HideKeyboardIntent: IntentAction<_HideKeyboardIntent>((_, _) => onHide()),
      },
      child: Container(
        height: Layout.keyboardToolbarHeight,
        decoration: BoxDecoration(
          color: c.bgElevated,
          border: Border(top: BorderSide(color: c.borderSubtle)),
        ),
        child: Row(children: [
          Expanded(
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: Space.hair),
              children: items,
            ),
          ),
          Container(width: Stroke.hair, height: IconSize.xl.px, color: c.border),
          Button.icon(Ico.keyboardHide,
              key: const ValueKey('kb-hide'),
              intent: const _HideKeyboardIntent(),
              size: ControlSize.xl,
              glyph: IconSize.xl,
              radius: Radii.md,
              color: c.iconSecondary,
              semanticLabel: 'Hide keyboard'),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Block menu (desktop, from the ⋮⋮ handle)

enum BlockAction { turnInto, moveUp, moveDown, duplicate, delete, color, select, copy, setDate }

class BlockMenu extends StatefulWidget {
  const BlockMenu({
    super.key,
    required this.kind,
    required this.onAction,
    required this.onTurnInto,
    required this.onColor,
    this.onAskAgent,
    this.onAskAi,
    this.count = 1,
    this.color,
  });
  final String kind;
  final ValueChanged<BlockAction> onAction;
  final ValueChanged<String> onTurnInto;
  final ValueChanged<String> onColor;
  final VoidCallback? onAskAgent;

  /// Ask AI about the block(s); the answer goes after them.
  final VoidCallback? onAskAi;

  /// How many blocks the menu acts on.
  final int count;

  /// The block's colour (ticked in the colour menu).
  final String? color;

  @override
  State<BlockMenu> createState() => _BlockMenuState();
}

class _BlockMenuState extends State<BlockMenu> {
  int _sub = 0; // 1: turn into, 2: colour

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    if (_sub == 1) {
      final types = blockRegistry.turnIntoTypes;
      return SlashMenu(
        types: types,
        active: types.indexWhere((t) => t.kind == widget.kind),
        onPick: widget.onTurnInto,
        onHover: (_) {},
        title: 'Turn into',
        grouped: false,
      );
    }
    if (_sub == 2) return ColorMenu(current: widget.color, onPick: widget.onColor);
    final type = blockRegistry.of(widget.kind);
    final canTurn = blockRegistry.turnIntoTypes.any((t) => t.kind == widget.kind) || widget.count > 1;
    return Actions(
      actions: {
        _BlockMenuSubIntent: IntentAction<_BlockMenuSubIntent>(
          (intent, _) => setState(() => _sub = intent.sub),
        ),
        _BlockAskAiIntent: IntentAction<_BlockAskAiIntent>(
          (_, _) => widget.onAskAi?.call(),
          enabled: (_) => widget.onAskAi != null,
        ),
        _BlockAskAgentIntent: IntentAction<_BlockAskAgentIntent>(
          (_, _) => widget.onAskAgent?.call(),
          enabled: (_) => widget.onAskAgent != null,
        ),
        _BlockCommandIntent: IntentAction<_BlockCommandIntent>(
          (intent, _) => widget.onAction(intent.action),
        ),
      },
      child: MenuList(header: widget.count > 1 ? '${widget.count} blocks' : type.label, children: [
        if (canTurn)
          MenuItem(
              key: const ValueKey('menu-turn-into'),
              icon: Ico.turnInto,
              label: 'Turn into',
              intent: const _BlockMenuSubIntent(1),
              trailing: Icon20(Ico.chevronRight, size: IconSize.sm, color: c.iconTertiary)),
        if (type.colorable || widget.count > 1)
          MenuItem(
              key: const ValueKey('menu-color'),
              leading: IconX(Ix.color, color: c.iconPrimary),
              label: 'Color',
              intent: const _BlockMenuSubIntent(2),
              trailing: Icon20(Ico.chevronRight, size: IconSize.sm, color: c.iconTertiary)),
        if (widget.kind == Kinds.todo && widget.count == 1)
          const MenuItem(key: ValueKey('menu-set-date'), icon: Ico.clock, label: 'Set date',
              intent: _BlockCommandIntent(BlockAction.setDate)),
        if (canTurn || type.colorable) const MenuSeparator(),
        if (widget.onAskAi != null)
          MenuItem(key: const ValueKey('menu-ask-ai'), leading: AiMark(size: IconSize.md.px),
              label: 'Ask AI', intent: const _BlockAskAiIntent()),
        if (widget.onAskAgent != null)
          const MenuItem(key: ValueKey('menu-ask-agent'), icon: Ico.comment,
              label: 'Ask agent', intent: _BlockAskAgentIntent()),
        MenuItem(
            key: const ValueKey('menu-copy'),
            icon: Ico.link,
            label: 'Copy',
            intent: const _BlockCommandIntent(BlockAction.copy),
            trailing: Text(shortcutHint('Ctrl+C'), style: ts(context.type.uiSmall, c.textTertiary, weight: Weight.regular))),
        MenuItem(
            key: const ValueKey('menu-duplicate'),
            icon: Ico.duplicate,
            label: 'Duplicate',
            intent: const _BlockCommandIntent(BlockAction.duplicate),
            trailing: Text(shortcutHint('Ctrl+D'), style: ts(context.type.uiSmall, c.textTertiary, weight: Weight.regular))),
        const MenuItem(
            key: ValueKey('menu-up'),
            icon: Ico.arrowUp,
            label: 'Move up',
            intent: _BlockCommandIntent(BlockAction.moveUp)),
        const MenuItem(
            key: ValueKey('menu-down'),
            icon: Ico.arrowDown,
            label: 'Move down',
            intent: _BlockCommandIntent(BlockAction.moveDown)),
        const MenuSeparator(),
        MenuItem(
            key: const ValueKey('menu-delete'),
            icon: Ico.trash,
            label: 'Delete',
            intent: const _BlockCommandIntent(BlockAction.delete),
            trailing: Text('Del', style: ts(context.type.uiSmall, c.textTertiary, weight: Weight.regular))),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// Block sheet (mobile, from a long press)

class SheetResult {
  const SheetResult(this.action, [this.kind]);
  final BlockAction action;

  /// The kind for turnInto, the colour for color.
  final String? kind;
}

class BlockSheet extends StatefulWidget {
  const BlockSheet({super.key, required this.kind, this.count = 1, this.color,
      this.onAskAgent, this.onAskAi});
  final String kind;
  final int count;
  final String? color;
  final VoidCallback? onAskAgent;

  /// Ask AI about the block(s); the answer goes after them.
  final VoidCallback? onAskAi;

  @override
  State<BlockSheet> createState() => _BlockSheetState();
}

class _BlockSheetState extends State<BlockSheet> {
  int _sub = 0;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    void pop(SheetResult r) => Navigator.of(context).pop(r);
    if (_sub == 2) {
      return ColorMenu(sheet: true, current: widget.color, onPick: (v) => pop(SheetResult(BlockAction.color, v)));
    }
    final type = blockRegistry.of(widget.kind);
    final children = _sub == 1
        ? [
            const SheetHeader('Turn into'),
            for (final t in blockRegistry.turnIntoTypes)
              SheetItem(
                key: ValueKey('sheet-kind-${t.kind}'),
                leading: KindIcon(t, size: IconSize.xl.px, color: c.iconPrimary),
                label: t.label,
                selected: t.kind == widget.kind,
                intent: _BlockSheetTurnIntoIntent(t.kind),
              ),
          ]
        : [
            if (widget.count > 1) SheetHeader('${widget.count} blocks'),
            if (widget.onAskAi != null)
              const SheetItem(key: ValueKey('sheet-ask-ai'), leading: AiMark(),
                  label: 'Ask AI', intent: _BlockAskAiIntent()),
            if (widget.onAskAgent != null)
              const SheetItem(key: ValueKey('sheet-ask-agent'), icon: Ico.comment,
                  label: 'Ask agent', intent: _BlockAskAgentIntent()),
            const SheetItem(
                key: ValueKey('sheet-turn-into'),
                icon: Ico.turnInto,
                label: 'Turn into',
                intent: _BlockMenuSubIntent(1)),
            if (type.colorable || widget.count > 1)
              SheetItem(
                  key: const ValueKey('sheet-color'),
                  leading: IconX(Ix.color, size: IconSize.xl.px, color: c.iconPrimary),
                  label: 'Color',
                  intent: const _BlockMenuSubIntent(2)),
            if (widget.kind == Kinds.todo && widget.count == 1)
              const SheetItem(key: ValueKey('sheet-set-date'), icon: Ico.clock, label: 'Set date',
                  intent: _BlockCommandIntent(BlockAction.setDate)),
            if (widget.count == 1)
              SheetItem(
                  key: const ValueKey('sheet-select'),
                  leading: IconX(Ix.select, size: IconSize.xl.px, color: c.iconPrimary),
                  label: 'Select',
                  intent: const _BlockCommandIntent(BlockAction.select)),
            const SheetItem(
                key: ValueKey('sheet-up'),
                icon: Ico.arrowUp,
                label: 'Move up',
                intent: _BlockCommandIntent(BlockAction.moveUp)),
            const SheetItem(
                key: ValueKey('sheet-down'),
                icon: Ico.arrowDown,
                label: 'Move down',
                intent: _BlockCommandIntent(BlockAction.moveDown)),
            const SheetItem(
                key: ValueKey('sheet-duplicate'),
                icon: Ico.duplicate,
                label: 'Duplicate',
                intent: _BlockCommandIntent(BlockAction.duplicate)),
            const SheetItem(
                key: ValueKey('sheet-copy'),
                icon: Ico.link,
                label: 'Copy',
                intent: _BlockCommandIntent(BlockAction.copy)),
            Padding(padding: const EdgeInsets.symmetric(vertical: Space.xxs), child: HLine(color: c.borderSubtle)),
            const SheetItem(
                key: ValueKey('sheet-delete'),
                icon: Ico.trash,
                label: 'Delete',
                danger: true,
                intent: _BlockCommandIntent(BlockAction.delete)),
          ];
    return Actions(
      actions: {
        _BlockSheetTurnIntoIntent: IntentAction<_BlockSheetTurnIntoIntent>(
          (intent, _) => pop(SheetResult(BlockAction.turnInto, intent.kind)),
        ),
        _BlockAskAiIntent: IntentAction<_BlockAskAiIntent>(
          (_, ctx) {
            Navigator.of(ctx).pop();
            widget.onAskAi?.call();
          },
          enabled: (_) => widget.onAskAi != null,
        ),
        _BlockAskAgentIntent: IntentAction<_BlockAskAgentIntent>(
          (_, ctx) {
            Navigator.of(ctx).pop();
            widget.onAskAgent?.call();
          },
          enabled: (_) => widget.onAskAgent != null,
        ),
        _BlockMenuSubIntent: IntentAction<_BlockMenuSubIntent>(
          (intent, _) => setState(() => _sub = intent.sub),
        ),
        _BlockCommandIntent: IntentAction<_BlockCommandIntent>(
          (intent, _) => pop(SheetResult(intent.action)),
        ),
      },
      child: SheetSurface(children: children),
    );
  }
}

// ---------------------------------------------------------------------------
// Link box

class LinkBox extends StatefulWidget {
  const LinkBox({super.key, required this.initial, required this.onDone});
  final String initial;
  final ValueChanged<String?> onDone;

  @override
  State<LinkBox> createState() => _LinkBoxState();
}

class _LinkBoxState extends State<LinkBox> {
  late final _ctl = TextEditingController(text: widget.initial);
  final _focus = FocusNode();

  @override
  void dispose() {
    _ctl.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final ty = context.type;
    return MenuSurface(
      width: Widths.dialog,
      padding: const EdgeInsets.all(Space.sm),
      child: Container(
        height: ControlSize.md.height,
        padding: const EdgeInsets.symmetric(horizontal: Space.sm),
        decoration: BlockDecoration(
          color: c.bgHover,
          borderRadius: BorderRadius.circular(Radii.md),
          border: Border.all(color: c.border),
        ),
        alignment: Alignment.centerLeft,
        child: PlainField(
          key: const ValueKey('link-field'),
          controller: _ctl,
          focusNode: _focus,
          autofocus: true,
          style: ts(ty.ui, c.textPrimary, weight: Weight.regular),
          placeholder: 'Paste link',
          onSubmitted: (v) => widget.onDone(v.trim()),
        ),
      ),
    );
  }
}

class _PickSlashKindIntent extends ValueIntent {
  const _PickSlashKindIntent(this.kind);
  final String kind;

  @override
  List<Object?> get props => [kind];
}

class _SelectionLinkIntent extends Intent {
  const _SelectionLinkIntent();
}

class _SelectionAskAgentIntent extends Intent {
  const _SelectionAskAgentIntent();
}

class _HideKeyboardIntent extends Intent {
  const _HideKeyboardIntent();
}

class _BlockMenuSubIntent extends ValueIntent {
  const _BlockMenuSubIntent(this.sub);
  final int sub;

  @override
  List<Object?> get props => [sub];
}

class _BlockAskAiIntent extends Intent {
  const _BlockAskAiIntent();
}

class _BlockAskAgentIntent extends Intent {
  const _BlockAskAgentIntent();
}

class _BlockCommandIntent extends ValueIntent {
  const _BlockCommandIntent(this.action);
  final BlockAction action;

  @override
  List<Object?> get props => [action];
}

class _BlockSheetTurnIntoIntent extends ValueIntent {
  const _BlockSheetTurnIntoIntent(this.kind);
  final String kind;

  @override
  List<Object?> get props => [kind];
}
