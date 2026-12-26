// Small parts every database screen shares: option pills, the checkbox,
// menu rows, a toggle, and [showPanel] (a popover, or a bottom sheet on a compact screen).

import 'package:bb_ui/bb_ui.dart' as bb show Toggle;
import 'package:flutter/widgets.dart';

import '../ui.dart';
import 'db_icons.dart';
import 'db_tokens.dart';
import 'config.dart';

/// A select, multi-select or status option as a pill.
class Pill extends StatelessWidget {
  const Pill(this.label, {super.key, this.color, this.status = false, this.small = false,
    this.group});
  final String label;
  final String? color;
  final StatusGroup? group;

  /// Status pills are fully rounded with a dot before the label.
  final bool status;

  /// Board and gallery cards use a smaller pill (12px).
  final bool small;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final m = context.touch;
    final st = status && group != null
        ? TagStyle(switch (group!) {
            StatusGroup.todo => c.bgSecondary,
            StatusGroup.inProgress => c.infoBg,
            StatusGroup.complete => c.okBg,
          }, c.textPrimary)
        : c.tag(color);
    return Container(
      constraints: BoxConstraints(minHeight: small ? Db.smallPillHeight : Db.pillHeight),
      padding: EdgeInsets.symmetric(horizontal: small ? Space.xs : (m ? Space.sm : Space.xs)),
      decoration: BlockDecoration(color: st.bg, borderRadius: Radii.pill),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (status) ...[
          Container(
              width: small ? Db.smallPillDot : Sizes.dot,
              height: small ? Db.smallPillDot : Sizes.dot,
              decoration: BoxDecoration(color: c.tone(color), shape: BoxShape.circle)),
          const Gap(Space.xxs),
        ],
        Flexible(
          child: Text(label.isEmpty ? ' ' : label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: ts(context.type.uiSmall, st.text, weight: Weight.strong)),
        ),
      ]),
    );
  }
}

/// The 16 px checkbox of checkbox properties.
class DbCheckbox extends StatelessWidget {
  const DbCheckbox({super.key, required this.checked, this.size = Db.checkbox});
  final bool checked;
  final double size;

  @override
  Widget build(BuildContext context) {
    return StacksCheckbox(checked: checked, size: size,
    );
  }
}

/// A menu row with a database icon.
MenuItem dbItem(BuildContext context, String label, DbIco? icon,
        {Key? key, required Intent intent, Widget? trailing, bool selected = false, bool danger = false, Ico? ico}) =>
    MenuItem(
      key: key,
      label: label,
      intent: intent,
      icon: ico,
      leading: icon == null
          ? null
          : DbIcon(icon, size: context.metrics.icon.px, color: danger ? context.colors.inlineCodeText : context.colors.iconPrimary),
      trailing: trailing,
      selected: selected,
      danger: danger,
    );

/// The grey value and chevron at the end of a menu row ("Type  Text ›").
Widget menuValue(BuildContext context, String value, {bool chevron = true}) {
  final c = context.colors;
  return Row(mainAxisSize: MainAxisSize.min, children: [
    ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: Db.menuValue),
      child: Text(value,
          maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(context.type.ui, c.textTertiary, weight: Weight.regular)),
    ),
    if (chevron) ...[const Gap(Space.hair), Icon20(Ico.chevronRight, size: IconSize.sm, color: c.iconTertiary)],
  ]);
}

/// An on/off switch (view settings): bb_ui's, shown in a row that toggles
/// it.
class Toggle extends StatelessWidget {
  const Toggle({super.key, required this.on});
  final bool on;

  @override
  Widget build(BuildContext context) => bb.Toggle(value: on, intent: _InertToggleIntent.new);
}

class _InertToggleIntent extends ValueIntent {
  const _InertToggleIntent(this.value);
  final bool value;

  @override
  List<Object?> get props => [value];
}

/// Shows [content] as a popover under [anchor], or in a bottom sheet on a
/// compact screen. Completes with what it pops.
Future<T?> showPanel<T>(BuildContext context, Rect anchor, WidgetBuilder content, {double width = Widths.menu}) {
  if (context.sizeClass.isCompact) {
    return showSheet<T>(
      context,
      (ctx) => SheetSurface(children: [
        Padding(padding: const EdgeInsets.symmetric(horizontal: Space.md), child: content(ctx)),
      ]),
    );
  }
  return showPopover<T>(
    context,
    anchor,
    (ctx) => MenuSurface(
      width: width,
      padding: const EdgeInsets.all(Space.xs),
      child: content(ctx),
    ),
  );
}

/// Shows [content] over [anchor] (a cell editor) at the cell's top-left, at
/// least the cell's width; a sheet on a compact screen.
Future<T?> showOverCell<T>(BuildContext context, Rect anchor, WidgetBuilder content, {double? width}) {
  if (context.sizeClass.isCompact) return showPanel<T>(context, anchor, content);
  return Navigator.of(context).push(_OverCellRoute<T>(anchor, width, content, Motion.of(context).fast));
}

class _OverCellRoute<T> extends PopupRoute<T> {
  _OverCellRoute(this.anchor, this.width, this.builder, this.duration);
  final Duration duration;
  final Rect anchor;
  final double? width;
  final WidgetBuilder builder;

  @override
  Color? get barrierColor => null;
  @override
  bool get barrierDismissible => true;
  @override
  String? get barrierLabel => 'Close';
  @override
  Duration get transitionDuration => duration;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    final w = width ?? (anchor.width < Db.cellEditorMin ? Db.cellEditorMin : anchor.width);
    return CustomSingleChildLayout(
      delegate: _OverCellLayout(anchor, w),
      child: MenuSurface(child: builder(context)),
    );
  }

  @override
  Widget buildTransitions(
          BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) =>
      FadeTransition(opacity: animation, child: child);
}

/// At the cell's top-left, moved left and up as needed to stay on screen.
class _OverCellLayout extends SingleChildLayoutDelegate {
  _OverCellLayout(this.anchor, this.width);
  final Rect anchor;
  final double width;

  static const margin = Space.sm;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints c) =>
      BoxConstraints.tightFor(width: width).copyWith(maxHeight: c.maxHeight - 2 * margin);

  @override
  Offset getPositionForChild(Size size, Size child) {
    final left = anchor.left.clamp(margin, (size.width - child.width - margin).clamp(margin, double.infinity));
    final top = anchor.top.clamp(margin, (size.height - child.height - margin).clamp(margin, double.infinity));
    return Offset(left, top);
  }

  @override
  bool shouldRelayout(_OverCellLayout old) => old.anchor != anchor || old.width != width;
}

/// A quiet value with a chevron that opens a menu or a panel: a rule's parts
/// and the chips of the rules bar.
class ChipBtn extends StatelessWidget {
  const ChipBtn({super.key, required this.label, required this.onTap, this.icon, this.active = false});
  final String label;
  final VoidCallback onTap;
  final DbIco? icon;

  /// Tinted and round (a rule that applies, in the rules bar).
  final bool active;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final fg = active ? c.accent : c.textSecondary;
    return Hover(
      onTap: onTap,
      radius: active ? Db.chipRadius : Radii.md,
      selected: active,
      selectedColor: c.accent.withValues(alpha: Alpha.tint),
      padding: const EdgeInsets.symmetric(horizontal: Space.sm),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: ControlSize.xs.height),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[DbIcon(icon!, size: IconSize.xs.px, color: fg), const Gap(Space.xxs)],
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: Db.chipLabel),
            child: Text(label,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(context.type.uiSmall, fg, weight: Weight.strong)),
          ),
          const Gap(Space.hair),
          Icon20(Ico.chevronDown, size: IconSize.xs, color: fg),
        ]),
      ),
    );
  }
}

/// A back row at the top of a sub-menu: "‹ Title".
Widget menuBack(BuildContext context, String title, Intent intent) {
  final c = context.colors;
  return Padding(
    padding: const EdgeInsets.only(bottom: Space.xxs),
    child: Row(children: [
      Button.icon(Ico.chevronLeft, intent: intent, size: ControlSize.xs, glyph: IconSize.sm, semanticLabel: 'Back'),
      const Gap(Space.xxs),
      Expanded(child: Text(title, style: ts(context.type.ui, c.textPrimary, weight: Weight.strong))),
    ]),
  );
}
