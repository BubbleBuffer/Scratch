// Today shows the selected day, its tasks/schedule, and its single Daily Note card.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../core/paths.dart';
import 'addon_panels.dart';
import '../features/bakeoff.dart';
import '../features/today_view.dart';
import '../features/today_day_note.dart';
import '../features/today_date_strip.dart';
import '../features/sync/conflicts.dart' show ConflictHomeSection;
import '../features/sync/sync_indicator.dart';
import '../state/app_state.dart';
import '../state/pages_store.dart';
import '../state/reminder_store.dart';
import '../ui/ui.dart';
import '../ui/toast.dart';
import 'mobile_bar.dart';
import 'mobile_page_history.dart';
import 'navigation.dart';
import 'page_links.dart';
import 'search.dart';
import 'sidebar.dart';

// ---------------------------------------------------------------------------
// Home

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.startedAtUs, this.restoreLastPage = false});
  final int? startedAtUs;

  /// Reopen the page that was open when the app last ran (at start).
  final bool restoreLastPage;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _scroll = ScrollController();
  final _listKey = GlobalKey();
  late final PagesStore _pages = context.read<PagesStore>();
  late final ReminderStore _reminders = context.read<ReminderStore>();
  late final PageLinkListener _pageLinks = PageLinkListener(
    (link) => openPageLink(context, link),
  );
  bool _layoutLogged = false;

  @override
  void initState() {
    super.initState();
    BootTiming.mark('home built');
    searchRequest.addListener(_focusSearch);
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      BootTiming.mark('home first frame');
      _pages.rowAt(0);
      final s = widget.startedAtUs;
      final ms = s == null
          ? -1
          : (clockNow().microsecondsSinceEpoch - s) / 1000.0;
      Bakeoff.instance.log(
        'list-visible ms-since-main=${ms.toStringAsFixed(0)} pages=${_pages.count}',
      );
      final reminders = _reminders;
      final launchTap = reminders.hasPendingTap;
      reminders.bind(
        taps: (payload) => openReminder(context, payload),
        showToast: (title, body) => showErrorToast(context, '$title\n$body'),
      );
      final restore = widget.restoreLastPage && !launchTap;
      if (_pageLinks.enabled) {
        unawaited(_startPageLinks(restore: restore));
      } else if (restore) {
        _restoreLastPage();
      }
    });
  }

  /// Opens the page link that started the app, if there is one; it replaces
  /// the restored page. Otherwise the last page is restored as before.
  Future<void> _startPageLinks({required bool restore}) async {
    final initial = await _pageLinks.start();
    if (!mounted) return;
    if (initial != null) {
      await openPageLink(context, initial);
    } else if (restore) {
      await _restoreLastPage();
    }
  }

  /// Opens the page that was open at the last run, if it still exists.
  Future<void> _restoreLastPage() async {
    final ui = context.app.ui;
    final id = ui.lastPage;
    if (id == null) return;
    try {
      BootTiming.mark('restore last page: loadPage begin');
      final p = await context.app.vault.loadPage(id);
      BootTiming.mark('restore last page: loadPage done');
      if (!mounted) return;
      if (p.inTrash) throw StateError('in the trash');
      await openPage(context, id, p.title);
      BootTiming.mark('restore last page: openPage done');
    } catch (_) {
      if (ui.lastPage == id) {
        ui.lastPage = null;
        ui.changed();
      }
    }
  }

  @override
  void dispose() {
    _reminders.unbind();
    _pageLinks.dispose();
    searchRequest.removeListener(_focusSearch);
    _scroll.dispose();
    super.dispose();
  }

  void _focusSearch() {
    if (!mounted) return;
    if (context.sizeClass.isCompact) {
      pushScreen<void>(context, (_) => const SearchScreen(), name: '/search');
    } else {
      showSearchOverlay(context);
    }
  }

  void _logLayout(MediaQueryData mq, PagesStore pages) {
    if (_layoutLogged || pages.count == 0 || !Bakeoff.enabled) return;
    _layoutLogged = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      final list = _listKey.currentContext?.findRenderObject() as RenderBox?;
      if (list == null) return;
      final dpr = mq.devicePixelRatio;
      final lt = list.localToGlobal(Offset.zero);
      var big = -1;
      for (var i = 0; i < 20; i++) {
        if (pages.rowAt(i)?.title == 'Big page') {
          big = i;
          break;
        }
      }
      Bakeoff.instance.log(
        'layout dpr=$dpr big-index=$big '
        'list-top=${(lt.dy * dpr).round()} list-bottom=${((lt.dy + list.size.height) * dpr).round()} '
        'screen-w=${(mq.size.width * dpr).round()} screen-h=${(mq.size.height * dpr).round()}',
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final pages = context.watch<PagesStore>();
    final stack = PageStackScope.maybeOf(context);
    final route = ModalRoute.of(context);
    _logLayout(mq, pages);
    final body = context.sizeClass.isCompact
        ? _mobile(context, mq)
        : _desktop(context);
    return ValueListenableBuilder<bool>(
      valueListenable: MobilePageHistoryRoute.homeRevealing,
      builder: (_, revealing, child) => Offstage(
        offstage: (stack?.isCoveredByPage(route) ?? false) && !revealing,
        child: child,
      ),
      child: body,
    );
  }

  NotificationListener<ScrollNotification> _scrollView(List<Widget> slivers) =>
      NotificationListener(
        onNotification: (s) {
          if (s.metrics.axis != Axis.vertical) return false;
          if (s is ScrollStartNotification) {
            Bakeoff.instance.scrollStarted('list');
          }
          if (s is ScrollEndNotification) Bakeoff.instance.scrollEnded();
          return false;
        },
        child: CustomScrollView(
          key: _listKey,
          controller: _scroll,
          slivers: slivers,
        ),
      );

  Widget _organizer(BuildContext context) => const TodayView(
    includeStrip: false,
    note: TodayDayNote(),
  );

  // ---- desktop ----
  Widget _desktop(BuildContext context) {
    final c = context.colors;
    return ColoredBox(
      color: c.desk,
      child: Row(
        children: [
          const Sidebar(),
          Expanded(
            child: Column(
              children: [
                SizedBox(
                  height: Layout.topbarHeight,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Space.md),
                    child: Row(
                      children: [
                        const SidebarReopenButton(),
                        const CollapsedFeedbackButton(),
                        const HistoryNavButtons(),
                        const Gap(Space.sm),
                        const TodayCalendarSwitch(mode: TodayMode.day),
                        const Spacer(),
                        const SyncIndicator(),
                        const Gap(Space.xs),
                        const AddonHeaderActions(),
                      ],
                    ),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: Space.xl),
                  child: TodayDateStrip(),
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final width = math.min(box.maxWidth, HomeLayout.width);
                      final gutter =
                          (box.maxWidth - width) / 2 + HomeLayout.margin;
                      return _scrollView([
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                              gutter,
                              Space.xxl,
                              gutter,
                              0,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [_organizer(context)],
                            ),
                          ),
                        ),
                        const SliverToBoxAdapter(
                          child: SizedBox(height: HomeLayout.endPadding),
                        ),
                      ]);
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ---- mobile ----
  Widget _mobile(BuildContext context, MediaQueryData mq) {
    final c = context.colors;
    return ColoredBox(
      color: c.desk,
      child: Padding(
        padding: EdgeInsets.only(
          left: mq.padding.left,
          top: mq.padding.top,
          right: mq.padding.right,
          bottom: mq.viewInsets.bottom,
        ),
        child: Column(
          children: [
            const MobileShellBar(
              onTodayOrCalendar: true,
              center: Align(
                alignment: Alignment.center,
                child: TodayCalendarSwitch(mode: TodayMode.day),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(Space.md, Space.xxs, Space.md, 0),
              child: TodayDateStrip(),
            ),
            Expanded(child: _mobileHome(context)),
          ],
        ),
      ),
    );
  }

  Widget _mobileHome(BuildContext context) {
    return _scrollView([
      const SliverToBoxAdapter(child: ConflictHomeSection()),
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Space.lg, Space.lg, Space.lg, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [_organizer(context)],
          ),
        ),
      ),
      const SliverToBoxAdapter(
        child: SizedBox(height: HomeLayout.compactEndPadding),
      ),
    ]);
  }
}

/// Retained wrapper for add-ons transitioning to [MobileShellBar].
class ShellMobileFrame extends StatelessWidget {
  const ShellMobileFrame({
    super.key,
    required this.destinationId,
    required this.child,
    this.onPages,
    this.onToday,
    this.showDock = true,
  });
  final String destinationId;
  final Widget child;
  final VoidCallback? onPages, onToday;
  final bool showDock;

  @override
  Widget build(BuildContext context) => child;
}
