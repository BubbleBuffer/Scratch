import 'package:flutter/widgets.dart';

import 'tokens.dart';
import 'page_icon.dart';

/// The same small patch wherever an item identifies its space.
class SpaceDot extends StatelessWidget {
  const SpaceDot(this.name, {super.key});
  final String? name;

  @override
  Widget build(BuildContext context) {
    final color = spacePatch(
      name,
      context.colors.dark ? Brightness.dark : Brightness.light,
    )?.fill;
    return color == null
        ? const SizedBox.shrink()
        : Container(
            width: SpaceMark.size,
            height: SpaceMark.size,
            decoration: BlockDecoration(
              color: color,
              borderRadius: BorderRadius.circular(SpaceMark.radius),
            ),
          );
  }
}

/// A quiet 6 px circular dot indicating a page's space accent colour.
class SpaceColorDot extends StatelessWidget {
  const SpaceColorDot(this.name, {super.key});
  final String? name;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final color = spaceColor(name, c.dark ? Brightness.dark : Brightness.light);
    if (color == null) return const SizedBox.shrink();
    return Container(
      width: SidebarTree.spaceDot,
      height: SidebarTree.spaceDot,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

/// Emoji remains authored content; document glyphs use the patch ink.
class SpaceIconTile extends StatelessWidget {
  const SpaceIconTile({
    super.key,
    this.icon,
    this.patch,
    this.size = SpaceTile.size,
    this.glyphSize,
    this.color,
  });
  final String? icon;
  final SpacePatch? patch;
  final double size;
  final double? glyphSize;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    if (patch == null) {
      return PageIcon(icon: icon, size: glyphSize ?? size, color: color);
    }
    return Container(
      width: size,
      height: size,
      decoration: BlockDecoration(color: patch!.fill, borderRadius: Radii.ctl),
      alignment: Alignment.center,
      child: PageIcon(
        icon: icon,
        size: glyphSize ?? size * SpaceTile.glyphShare,
        color: patch!.ink,
      ),
    );
  }
}
