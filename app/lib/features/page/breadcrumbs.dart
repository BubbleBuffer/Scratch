// The desktop top bar's breadcrumbs: the page's ancestors and the page,
// each with its icon, separated by "/". More than three ancestors collapse
// the middle ones into "…".

import 'package:flutter/widgets.dart';

import '../../shell/navigation.dart';
import '../../ui/database/db_icons.dart';
import '../../state/app_state.dart';
import '../../state/pages_store.dart';
import '../../ui/ui.dart';

class Breadcrumbs extends StatelessWidget {
  const Breadcrumbs({
    super.key,
    required this.pageId,
    required this.title,
    this.icon,
  });
  final String pageId;

  /// The current page's title and icon (live from the editor).
  final String title;
  final String? icon;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final ty = context.type;
    final pages = context.watch<PagesStore>();
    var crumbs = pages.ancestors(pageId);
    final collapsed = crumbs.length > 3;
    if (collapsed) {
      crumbs = [crumbs.first, ...crumbs.sublist(crumbs.length - 2)];
    }

    String? spaceFor(String key) {
      final id = key == 'crumb-current' ? pageId : key.substring(6);
      final ancestors = pages.ancestors(id);
      return ancestors.isEmpty ? pages.meta(id)?.color : ancestors.first.color;
    }

    Widget crumb(
      String key,
      String? icon,
      String title,
      VoidCallback? onTap, {
      double maxWidth = CrumbSize.crumb,
      bool database = false,
    }) {
      final spaceName = spaceFor(key);
      final id = key == 'crumb-current' ? pageId : key.substring(6);
      final label = pageLabelOf(context, id, title);
      final style = ts(ty.ui, c.textPrimary, weight: onTap == null ? Weight.strong : Weight.regular);
      final glyph = database && (icon == null || icon.isEmpty)
          ? DbIcon(DbIco.database, size: IconSize.sm.px, color: c.iconSecondary)
          : PageIcon(icon: icon, size: IconSize.sm.px, color: c.iconSecondary);
      return Hover(
        key: ValueKey(key),
        radius: Radii.sm,
        onTap: onTap,
        padding: const EdgeInsets.symmetric(horizontal: Space.xs),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: ControlSize.xs.height),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (spaceName != null) ...[
                SpaceColorDot(spaceName),
                const Gap(Space.xs),
              ],
              glyph,
              const Gap(Space.xs),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxWidth),
                child: Text(
                  label.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: label.firstLine
                      ? firstLineStyle(style, c.textTertiary)
                      : style,
                ),
              ),
            ],
          ),
        ),
      );
    }

    Widget slash() => Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.hair),
      child: Text('/', style: ts(ty.ui, c.textTertiary, weight: Weight.regular)),
    );

    final out = <Widget>[];
    for (var i = 0; i < crumbs.length; i++) {
      final m = crumbs[i];
      out.add(
        crumb(
          'crumb-${m.id}',
          m.icon,
          m.title,
          () => openPage(context, m.id, m.title, stack: true),
          database: m.isDatabase,
        ),
      );
      out.add(slash());
      if (collapsed && i == 0) {
        out.add(
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.xs),
            child: Text('…', style: ts(ty.ui, c.textTertiary, weight: Weight.regular)),
          ),
        );
        out.add(slash());
      }
    }
    out.add(crumb('crumb-current', icon, title, null, maxWidth: CrumbSize.current));
    // A narrow window clips the trail rather than overflowing the bar.
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const NeverScrollableScrollPhysics(),
      child: Row(mainAxisSize: MainAxisSize.min, children: out),
    );
  }
}
