// More app icons for the editor and page chrome (toggle, callout, image,
// history...): the kit's own icon where it has one, Lucide for the rest.
// [IconBtnX] is [IconBtn] for these icons.

import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'kit.dart';

/// An [Ico] at any [size], where [Icon20] takes a step of the icon scale: a
/// glyph that fills a box sized by its parent.
Widget icoAt(Ico icon, double size, Color color, {bool filled = false}) =>
    SizedBox.square(dimension: size, child: FittedBox(child: Icon20(icon, color: color, filled: filled)));

enum Ix {
  triangle,
  callout,
  columns,
  image,
  file,
  bookmark,
  toc,
  mention,
  calendar,
  color,
  underline,
  bold,
  italic,
  strike,
  redo,
  restore,
  lock,
  history,
  import,
  export,
  starFilled,
  smile,
  fullWidth,
  textSize,
  move,
  linkPage,
  subPage,
  collapse,
  menu,
  backlink,
  select,
  folder,
  reposition,
  arrowLeft,
  arrowRight,
  table,

  /// Send feedback (Lucide message-square-warning).
  feedback,
}

/// The kit's icon behind each [Ix] it has one for.
const _kit = <Ix, Ico>{
  Ix.triangle: Ico.play,
  Ix.image: Ico.image,
  Ix.file: Ico.attach,
  Ix.bookmark: Ico.bookmark,
  Ix.mention: Ico.atSign,
  Ix.calendar: Ico.calendar,
  Ix.redo: Ico.redo,
  Ix.restore: Ico.rotateCcw,
  Ix.lock: Ico.lock,
  Ix.history: Ico.history,
  Ix.import: Ico.download,
  Ix.export: Ico.upload,
  Ix.starFilled: Ico.star,
  Ix.smile: Ico.smile,
  Ix.subPage: Ico.filePlus,
  Ix.menu: Ico.menu,
  Ix.folder: Ico.folder,
  Ix.arrowLeft: Ico.arrowLeft,
  Ix.arrowRight: Ico.arrowRight,
};

/// The Lucide glyph behind every other [Ix].
const _lucide = <Ix, IconData>{
  Ix.callout: LucideIcons.squareDot,
  Ix.columns: LucideIcons.columns2,
  Ix.toc: LucideIcons.tableOfContents,
  Ix.color: LucideIcons.baseline,
  Ix.underline: LucideIcons.underline,
  Ix.bold: LucideIcons.bold,
  Ix.italic: LucideIcons.italic,
  Ix.strike: LucideIcons.strikethrough,
  Ix.fullWidth: LucideIcons.moveHorizontal,
  Ix.textSize: LucideIcons.aLargeSmall,
  Ix.move: LucideIcons.folderInput,
  Ix.linkPage: LucideIcons.fileSymlink,
  Ix.collapse: LucideIcons.chevronsLeft,
  Ix.backlink: LucideIcons.arrowUpLeft,
  Ix.select: LucideIcons.squareCheckBig,
  Ix.reposition: LucideIcons.move,
  Ix.table: LucideIcons.table,
  Ix.feedback: LucideIcons.messageSquareWarning,
};

const _filled = {Ix.triangle, Ix.starFilled};

class IconX extends StatelessWidget {
  const IconX(this.icon, {super.key, this.size, required this.color});
  final Ix icon;

  /// The icon's box; [IconSize.lg] by default. Any size, so a glyph can
  /// scale with the box it fills.
  final double? size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final size = this.size ?? IconSize.lg.px;
    final ico = _kit[icon];
    if (ico != null) return icoAt(ico, size, color, filled: _filled.contains(icon));
    return Icon(_lucide[icon], size: size, color: color);
  }
}

/// A square button with an [Ix] icon (the counterpart of IconBtn).
class IconBtnX extends StatelessWidget {
  const IconBtnX(this.icon,
      {super.key,
      this.onTap,
      this.size = ControlSize.sm,
      this.glyph = IconSize.lg,
      this.color,
      this.radius = Radii.md,
      this.selected = false,
      this.semanticLabel,
      this.tooltip,
      this.command});
  final Ix icon;
  final VoidCallback? onTap;
  final ControlSize size;
  final IconSize glyph;
  final double radius;
  final Color? color;
  final bool selected;
  final String? semanticLabel;

  /// Tooltip text; defaults to [semanticLabel] (see IconBtn).
  final String? tooltip;

  /// The registered command this button runs; the tooltip shows its shortcut.
  final String? command;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final tip = tooltip ?? semanticLabel;
    final button = Semantics(
      button: true,
      label: semanticLabel ?? tooltip ?? icon.name,
      child: Hover(
        onTap: onTap,
        radius: radius,
        selected: selected,
        selectedColor: c.bgPressed,
        child: SizedBox(
          width: size.height,
          height: size.height,
          child: Center(child: IconX(icon, size: glyph.px, color: color ?? c.iconSecondary)),
        ),
      ),
    );
    return tip == null ? button : AppTooltip(label: tip, command: command, child: button);
  }
}
