// The app shell: WidgetsApp (no Material), the theme from the tokens
// (following the system brightness unless forced), the density from the
// platform (touch on phones and tablets, pointer on desktop), the size class
// from the window size, the same tokens for the kit's widgets, and the
// registered commands' keyboard shortcuts.

import 'package:bb_ui/chat.dart' show BbThemeScope;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/widgets.dart';

import '../feedback/feedback_host.dart';
import '../registry/command_registry.dart';
import '../ui/app_name.dart';
import '../ui/ui.dart';
import 'addon_panels.dart';
import 'navigation.dart';
import 'page_stack.dart';

/// The size class of a window of [size]. An Android window whose shortest
/// side is under 600 is a phone, compact in both orientations. The wide frame (the sidebar
/// beside the page pile) needs more room than bb_ui's medium width, so the
/// shell counts a window narrower than [ShellLayout.compactBelow] as compact.
SizeClass shellSizeClass(Size size) =>
    size.width < ShellLayout.compactBelow ||
        (defaultTargetPlatform == TargetPlatform.android && size.shortestSide < 600)
    ? SizeClass.compact
    : SizeClass.forWidth(size.width);

class NotesShell extends StatefulWidget {
  const NotesShell({
    super.key,
    required this.home,
    this.forceDark,
    this.navigatorKey,
    this.wrap,
    this.density,
  });
  final Widget home;
  final bool? forceDark;

  /// How the user points; null follows the platform.
  final Density? density;
  final GlobalKey<NavigatorState>? navigatorKey;

  /// Wraps everything below the theme (the app scope goes here).
  final Widget Function(Widget child)? wrap;

  @override
  State<NotesShell> createState() => _NotesShellState();
}

class _NotesShellState extends State<NotesShell> {
  final _stack = PageStackNavigator();
  @override
  void dispose() {
    _stack.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final navKey = widget.navigatorKey ?? appNavigatorKey;
    return WidgetsApp(
      title: appName,
      color: AppColors.light.accent,
      navigatorKey: navKey,
      navigatorObservers: [_stack],
      debugShowCheckedModeBanner: false,
      pageRouteBuilder: <T>(RouteSettings settings, WidgetBuilder builder) =>
          PageRouteBuilder<T>(
            settings: settings,
            pageBuilder: (c, a, b) => builder(c),
          ),
      builder: (context, child) {
        final dark =
            widget.forceDark ??
            MediaQuery.platformBrightnessOf(context) == Brightness.dark;
        final colors = dark ? AppColors.darkTheme : AppColors.light;
        final density =
            widget.density ?? Density.forPlatform(defaultTargetPlatform);
        final size = MediaQuery.sizeOf(context);
        Widget app = AppTheme(
          colors: colors,
          density: density,
          child: DefaultTextStyle(
            style: ts(density.type.body, colors.textPrimary),
            child: ScrollConfiguration(
              behavior: const AppScrollBehavior(),
              child: DefaultSelectionStyle(
                cursorColor: colors.textPrimary,
                selectionColor: colors.textSelection,
                child: ColoredBox(
                  color: colors.desk,
                  child: _SideInsets(child: CallbackShortcuts(
                    bindings: {
                      for (final c in commandRegistry.all)
                        for (final s in c.boundShortcuts)
                          s: () {
                            final ctx = navKey.currentContext;
                            if (ctx != null) commandRegistry.run(c.id, ctx);
                          },
                    },
                    // The kit's widgets (the chat outline) and their sheets
                    // read the same tokens through this scope.
                    child: BbThemeScope(
                      brightness: dark ? Brightness.dark : Brightness.light,
                      density: density,
                      child: FeedbackHost(
                        navigatorKey: navKey,
                        child: AddonPanelShell(
                          child: PageStackChrome(child: child!),
                        ),
                      ),
                    ),
                  )),
                ),
              ),
            ),
          ),
        );
        app = SizeClassScope(sizeClass: shellSizeClass(size), child: app);
        app = PageStackScope(stack: _stack, child: app);
        if (widget.wrap != null) app = widget.wrap!(app);
        return app;
      },
      home: PageStackHome(child: widget.home),
    );
  }
}

/// On a compact window the side insets (a phone in landscape) are taken here
/// for every screen and popup, and the strips show the desk colour behind.
/// Top and bottom stay with the screens.
class _SideInsets extends StatelessWidget {
  const _SideInsets({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final sides = context.sizeClass.isCompact
        ? EdgeInsets.only(left: media.padding.left, right: media.padding.right)
        : EdgeInsets.zero;
    // Always the same tree, so nothing below loses its state on rotation.
    return Padding(
      padding: sides,
      child: ClipRect(
        child: MediaQuery(
          data: sides == EdgeInsets.zero
              ? media
              : media
                    .removePadding(removeLeft: true, removeRight: true)
                    .copyWith(size: Size(media.size.width - sides.horizontal, media.size.height)),
          child: child,
        ),
      ),
    );
  }
}
