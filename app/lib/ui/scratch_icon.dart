import 'package:flutter/widgets.dart';

import 'tokens.dart';

/// Official rounded-stroke Scratch Notebook Cat icon mark.
class ScratchAppIcon extends StatelessWidget {
  const ScratchAppIcon({super.key, this.size = IconSize.xl});

  final IconSize size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: BlockClip(
      borderRadius: Radii.ctl,
      child: Image.asset(
        'assets/icons/app_icon_64.png',
        width: size.px,
        height: size.px,
        filterQuality: FilterQuality.medium,
      ),
    ),
  );
}
