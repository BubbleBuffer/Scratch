// Database icons: property types, view layouts and toolbar glyphs. The kit's
// icon where it has one; the rest are drawn here like the kit's (thin strokes
// on a 20-unit grid). The painter's corners are in that grid's units, not the
// UI's.
// ignore_for_file: bb_lints/tokens_only

import 'package:flutter/widgets.dart';

import '../icon_x.dart';
import '../ui.dart';

enum DbIco {
  title(Ico.letters),
  text(Ico.text),
  number(Ico.hash),
  select(Ico.select),
  multiSelect(Ico.bullets),
  status(Ico.status),
  date(Ico.calendar),
  checkbox(Ico.todo),
  url(Ico.link),
  email(Ico.atSign),
  phone(Ico.phone),
  relation(Ico.arrowUpRight),
  createdTime(Ico.clock),
  editedTime(Ico.clockPen),
  list(Ico.bullets),
  calendar(Ico.calendar),
  filter(Ico.funnel),
  sort(Ico.sort),
  sliders(Ico.slidersHorizontal),
  eye(Ico.eye),
  eyeOff(Ico.eyeOff),
  edit(Ico.pencil),
  pin(Ico.pin),
  sum(Ico.sigma),
  files(Ico.attach),
  formula(Ico.sigma),
  rollup(Ico.search),

  // Drawn here: the kit has no icon for these.
  table(),
  board(),
  gallery(),
  timeline(),
  lightning(),
  peekSide(),
  peekCenter(),
  fullPage(),
  wrap(),
  insertLeft(),
  insertRight(),
  group(),
  template(),
  layout(),
  database();

  const DbIco([this.kit]);

  /// The kit's icon for it, or null when it is drawn here.
  final Ico? kit;
}

class DbIcon extends StatelessWidget {
  const DbIcon(this.icon, {super.key, this.size, required this.color});
  final DbIco icon;

  /// The icon's box; [IconSize.lg] by default. Any size, like [IconX].
  final double? size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final size = this.size ?? IconSize.lg.px;
    if (icon.kit case final ico?) return icoAt(ico, size, color);
    return SizedBox.square(dimension: size, child: CustomPaint(painter: _DbIconPainter(icon, color)));
  }
}

class _DbIconPainter extends CustomPainter {
  _DbIconPainter(this.icon, this.color);
  final DbIco icon;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 20;
    canvas.scale(k);
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = Stroke.regular / k;
    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    void line(double x1, double y1, double x2, double y2) => canvas.drawLine(Offset(x1, y1), Offset(x2, y2), p);
    void poly(List<double> xy, {bool close = false, Paint? paint}) {
      final path = Path()..moveTo(xy[0], xy[1]);
      for (var i = 2; i < xy.length; i += 2) {
        path.lineTo(xy[i], xy[i + 1]);
      }
      if (close) path.close();
      canvas.drawPath(path, paint ?? p);
    }

    void rrect(double l, double t, double r, double b, double rad, {Paint? paint}) =>
        canvas.drawRRect(RRect.fromLTRBR(l, t, r, b, Radius.circular(rad)), paint ?? p);

    switch (icon) {
      case DbIco.table:
        rrect(3, 4.5, 17, 15.5, 2);
        line(3, 8.3, 17, 8.3);
        line(3, 11.9, 17, 11.9);
        line(8, 4.5, 8, 15.5);
      case DbIco.board:
        rrect(3, 4.5, 17, 15.5, 2);
        line(7.7, 4.5, 7.7, 15.5);
        line(12.3, 4.5, 12.3, 15.5);
      case DbIco.gallery:
        rrect(3.5, 4, 9, 9.5, 1.5);
        rrect(11, 4, 16.5, 9.5, 1.5);
        rrect(3.5, 10.5, 9, 16, 1.5);
        rrect(11, 10.5, 16.5, 16, 1.5);
      case DbIco.timeline:
        line(3.5, 5.5, 10.5, 5.5);
        line(7, 10, 16.5, 10);
        line(5, 14.5, 12, 14.5);
      case DbIco.lightning:
        poly([11.2, 2.8, 5, 11, 9.8, 11, 8.8, 17.2, 15, 9, 10.2, 9, 11.2, 2.8], close: true);
      case DbIco.peekSide:
        rrect(3, 4, 17, 16, 2);
        rrect(10.5, 5.5, 15.5, 14.5, 1, paint: fill);
      case DbIco.peekCenter:
        rrect(3, 4, 17, 16, 2);
        rrect(6.5, 6.5, 13.5, 13.5, 1, paint: fill);
      case DbIco.fullPage:
        rrect(3, 4, 17, 16, 2);
        rrect(5, 6, 15, 14, 1, paint: fill);
      case DbIco.wrap:
        line(3.5, 5, 16.5, 5);
        canvas.drawPath(
            Path()
              ..moveTo(3.5, 10)
              ..lineTo(13.5, 10)
              ..arcToPoint(const Offset(13.5, 15), radius: const Radius.circular(2.5))
              ..lineTo(10, 15),
            p);
        poly([11.8, 13.2, 10, 15, 11.8, 16.8]);
        line(3.5, 15, 7, 15);
      case DbIco.insertLeft:
        line(15.5, 4, 15.5, 16);
        line(12, 10, 4, 10);
        poly([7, 7, 4, 10, 7, 13]);
      case DbIco.insertRight:
        line(4.5, 4, 4.5, 16);
        line(8, 10, 16, 10);
        poly([13, 7, 16, 10, 13, 13]);
      case DbIco.group:
        rrect(3.5, 4, 16.5, 8.5, 1.5);
        rrect(3.5, 11.5, 16.5, 16, 1.5);
      case DbIco.template:
        rrect(4.5, 3, 15.5, 17, 2);
        line(7.5, 7, 12.5, 7);
        line(7.5, 10, 12.5, 10);
        line(7.5, 13, 10.5, 13);
      case DbIco.layout:
        rrect(3, 4, 17, 16, 2);
        line(3, 8, 17, 8);
        line(8, 8, 8, 16);
      case DbIco.database:
        rrect(3, 4.5, 17, 15.5, 2);
        line(3, 8.3, 17, 8.3);
        line(8, 8.3, 8, 15.5);
        line(3, 11.9, 17, 11.9);
      default:
        assert(icon.kit != null, 'no drawing for $icon');
    }
  }

  @override
  bool shouldRepaint(_DbIconPainter old) => old.icon != icon || old.color != color;
}

/// The layout icon of a view kind.
DbIco viewIcon(ViewKindName kind) => switch (kind) {
      ViewKindName.table => DbIco.table,
      ViewKindName.board => DbIco.board,
      ViewKindName.list => DbIco.list,
      ViewKindName.gallery => DbIco.gallery,
      ViewKindName.calendar => DbIco.calendar,
      ViewKindName.timeline => DbIco.timeline,
    };

/// Mirrors the bridge's ViewKind so this file does not import the bridge.
enum ViewKindName { table, board, list, gallery, calendar, timeline }
