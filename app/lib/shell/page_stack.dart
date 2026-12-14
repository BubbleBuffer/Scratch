// Desktop & mobile route tracking + unified Back/Forward history.
import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../state/app_state.dart';
import '../state/pages_store.dart';
import '../ui/ui.dart';

enum NavKind { home, calendar, page }

class NavEntry {
  const NavEntry.home()
    : kind = NavKind.home,
      pageId = null,
      title = 'Today';
  const NavEntry.calendar()
    : kind = NavKind.calendar,
      pageId = null,
      title = 'Calendar';
  const NavEntry.page(String id, [this.title = ''])
    : kind = NavKind.page,
      pageId = id;

  final NavKind kind;
  final String? pageId;
  final String title;

  @override
  bool operator ==(Object other) =>
      other is NavEntry && other.kind == kind && other.pageId == pageId;

  @override
  int get hashCode => Object.hash(kind, pageId);
}

class PageStackNavigator extends NavigatorObserver with ChangeNotifier {
  final List<Route<dynamic>> pages = [];
  final List<Route<dynamic>> _routes = [];
  Route<dynamic>? get currentRoute => _routes.isEmpty ? null : _routes.last;

  /// Topmost non-popup [PageRoute] on the navigator.
  Route<dynamic>? get topPageRoute {
    for (var i = _routes.length - 1; i >= 0; i--) {
      if (_routes[i] is PageRoute) return _routes[i];
    }
    return null;
  }

  /// Whether [route] sits underneath another non-popup [PageRoute].
  bool isCoveredByPage(ModalRoute<dynamic>? route) =>
      route != null && topPageRoute != null && !identical(topPageRoute, route);

  /// Every route on the navigator, bottom first.
  List<Route<dynamic>> get routes => List.unmodifiable(_routes);
  final Map<String, String> titles = {};
  final Map<String, ValueChanged<String>> revealBlocks = {};
  final Map<String, ValueChanged<List<String>>> highlightBlocks = {};
  final Map<String, List<String>> _pendingHighlights = {};

  final List<NavEntry> _history = [const NavEntry.home()];
  int _historyIndex = 0;
  bool _replayingHistory = false;

  static const int maxHistory = 50;

  bool get canBack => _historyIndex > 0;
  bool get canForward => _historyIndex + 1 < _history.length;
  NavEntry get currentNav => _history[_historyIndex];
  List<NavEntry> get history => List.unmodifiable(_history);

  void recordNav(NavEntry entry) {
    if (_replayingHistory) return;
    if (_history[_historyIndex] == entry) {
      if (entry.kind == NavKind.page &&
          entry.title.isNotEmpty &&
          entry.title != _history[_historyIndex].title) {
        _history[_historyIndex] = entry;
      }
      return;
    }
    if (_historyIndex + 1 < _history.length) {
      _history.removeRange(_historyIndex + 1, _history.length);
    }
    _history.add(entry);
    if (_history.length > maxHistory) _history.removeAt(0);
    _historyIndex = _history.length - 1;
    _changed();
  }

  NavEntry? stepBack() {
    if (!canBack) return null;
    _historyIndex--;
    _changed();
    return _history[_historyIndex];
  }

  NavEntry? stepForward() {
    if (!canForward) return null;
    _historyIndex++;
    _changed();
    return _history[_historyIndex];
  }

  Future<T> runHistoryStep<T>(Future<T> Function() fn) async {
    _replayingHistory = true;
    try {
      return await fn();
    } finally {
      _replayingHistory = false;
    }
  }

  /// Queue a target until its editor registers, without awaiting route close.
  void queueHighlights(String pageId, List<String> blocks) {
    if (blocks.isEmpty) return;
    _pendingHighlights[pageId] = List.unmodifiable(blocks);
    SchedulerBinding.instance.addPostFrameCallback(
      (_) => deliverHighlights(pageId),
    );
  }

  void deliverHighlights(String pageId) {
    if (_disposed) return;
    final callback = highlightBlocks[pageId];
    final blocks = _pendingHighlights[pageId];
    if (callback == null || blocks == null) return;
    _pendingHighlights.remove(pageId);
    callback(blocks);
  }

  /// The first line of body text of each open sheet (for untitled pages).
  final Map<String, String> firstLines = {};
  Route<dynamic>? home;
  bool _disposed = false;
  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  String? idOf(Route<dynamic> route) =>
      route.settings.name == '/page' && route.settings.arguments is String
      ? route.settings.arguments as String
      : null;
  Route<dynamic>? routeFor(String id) {
    for (final route in pages) {
      if (idOf(route) == id) return route;
    }
    return null;
  }

  int indexOf(String id) => pages.indexWhere((r) => idOf(r) == id) + 1;
  String? get topId => pages.isEmpty ? null : idOf(pages.last);

  /// Records the first line of body text of open page [id] (empty: none).
  void setFirstLine(String id, String line) {
    if ((firstLines[id] ?? '') == line) return;
    if (line.isEmpty) {
      firstLines.remove(id);
    } else {
      firstLines[id] = line;
    }
    _changed();
  }

  void _changed() {
    if (_disposed) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!_disposed) notifyListeners();
      });
    } else {
      notifyListeners();
    }
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.add(route);
    if (route.isFirst) home = route;
    if (idOf(route) != null) pages.add(route);
    _changed();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pages.remove(route);
    _routes.remove(route);
    _changed();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pages.remove(route);
    _routes.remove(route);
    _changed();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final routeIndex = _routes.indexOf(oldRoute!);
    if (routeIndex >= 0) {
      _routes.removeAt(routeIndex);
      if (newRoute != null) _routes.insert(routeIndex, newRoute);
    }
    final index = pages.indexOf(oldRoute);
    if (index >= 0) {
      pages.removeAt(index);
      if (newRoute != null && idOf(newRoute) != null) {
        pages.insert(index, newRoute);
      }
    }
    _changed();
  }

  void popTo(Route<dynamic> route) =>
      navigator?.popUntil((r) => identical(r, route));
  void clearImmediately() {
    for (final route in List<Route<dynamic>>.of(pages).reversed) {
      navigator?.removeRoute(route);
    }
  }
}

class PageStackScope extends InheritedNotifier<PageStackNavigator> {
  const PageStackScope({
    super.key,
    required PageStackNavigator stack,
    required super.child,
  }) : super(notifier: stack);
  static PageStackNavigator of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PageStackScope>()!.notifier!;
  static PageStackNavigator? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PageStackScope>()?.notifier;
}

/// A page's name where pages are listed: its title, else the first line of
/// its body (live while it is open on the stack, else the stored
/// [firstLine]), else "Untitled".
({String text, bool firstLine}) pageLabel(
  PageStackNavigator? stack,
  String id,
  String title, {
  String firstLine = '',
}) {
  final line = stack?.firstLines[id];
  final bodyLine = line != null && line.trim().isNotEmpty ? line : firstLine;
  return (
    text: displayTitle(title, firstLine: bodyLine),
    firstLine: title.trim().isEmpty && bodyLine.trim().isNotEmpty,
  );
}

/// [pageLabel] with the stack and the stored first line from [context]
/// (an untitled page's label rebuilds when its metadata loads).
({String text, bool firstLine}) pageLabelOf(
  BuildContext context,
  String id,
  String title,
) {
  if (title.trim().isNotEmpty) {
    return (text: displayTitle(title), firstLine: false);
  }
  return pageLabel(
    PageStackScope.maybeOf(context),
    id,
    title,
    firstLine: context.watch<PagesStore>().meta(id)?.firstLine ?? '',
  );
}

/// [style] for a first-line stand-in title: tertiary text in italics.
TextStyle firstLineStyle(TextStyle style, Color tertiary) =>
    style.copyWith(color: tertiary, fontStyle: FontStyle.italic);

/// The label of page [id] as text: an untitled page shows its first line in
/// [tertiary] italics.
class PageLabel extends StatelessWidget {
  const PageLabel({
    super.key,
    required this.id,
    required this.title,
    required this.style,
    this.tertiary,
    this.maxLines = 1,
  });
  final String id, title;
  final TextStyle style;

  /// The colour of a first-line stand-in (textTertiary by default).
  final Color? tertiary;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final l = pageLabelOf(context, id, title);
    return Text(
      l.text,
      key: l.firstLine ? ValueKey('first-line-$id') : null,
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      style: l.firstLine
          ? firstLineStyle(style, tertiary ?? context.colors.textTertiary)
          : style,
    );
  }
}

/// Home stays laid out beneath open page routes.
class PageStackHome extends StatelessWidget {
  const PageStackHome({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    if (context.sizeClass.isCompact) return child;
    final stack = PageStackScope.of(context);
    final covered = stack.pages.isNotEmpty;
    return IgnorePointer(
      ignoring: covered,
      child: ExcludeSemantics(excluding: covered, child: child),
    );
  }
}

class SheetCover extends StatelessWidget {
  const SheetCover({
    super.key,
    required this.covered,
    required this.child,
    this.animation,
  });
  final bool covered;
  final Widget child;
  final Animation<double>? animation;
  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: covered,
      child: ExcludeSemantics(excluding: covered, child: child),
    );
  }
}

/// Desktop keyboard Escape handler for closing the active page back to Home.
class PageStackChrome extends StatelessWidget {
  const PageStackChrome({super.key, required this.child});
  final Widget child;

  /// Retained constant for existing references.
  static const fanDelay = Duration(milliseconds: 300);

  @override
  Widget build(BuildContext context) {
    if (context.sizeClass.isCompact) return child;
    final stack = PageStackScope.maybeOf(context);
    if (stack == null) return child;
    return Focus(
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent ||
            event.logicalKey != LogicalKeyboardKey.escape ||
            stack.pages.isEmpty ||
            !stack.pages.last.isCurrent) {
          return KeyEventResult.ignored;
        }
        final focused = FocusManager.instance.primaryFocus?.context;
        if (focused?.widget is EditableText ||
            focused?.findAncestorWidgetOfExactType<EditableText>() != null) {
          return KeyEventResult.ignored;
        }
        stack.navigator?.maybePop();
        return KeyEventResult.handled;
      },
      child: child,
    );
  }
}
