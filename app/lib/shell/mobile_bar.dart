// Consistent bar-free top bar for mobile screens + shared Day | Calendar toggle.

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../registry/command_registry.dart';
import '../services/addon_services.dart';
import '../ui/icon_x.dart';
import '../ui/ui.dart';
import 'navigation.dart';
import 'search.dart';

enum TodayMode { day, calendar }

class _SwitchTodayModeIntent extends ValueIntent {
  const _SwitchTodayModeIntent(this.mode);
  final TodayMode mode;

  @override
  List<Object?> get props => [mode];
}

/// Shared Day | Calendar segmented control used on Today and Calendar (Desktop + Mobile).
class TodayCalendarSwitch extends StatelessWidget {
  const TodayCalendarSwitch({super.key, required this.mode});

  final TodayMode mode;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    if (!const AddonServices().addonEnabled('tasks')) {
      return Text(
        'Today',
        style: ts(context.type.ui, c.textPrimary, weight: Weight.strong),
      );
    }
    return Actions(
      actions: {
        _SwitchTodayModeIntent: IntentAction<_SwitchTodayModeIntent>((
          intent,
          ctx,
        ) {
          if (intent.mode == mode) return;
          if (intent.mode == TodayMode.day) {
            goHome(ctx);
          } else {
            commandRegistry.run('calendar.open', ctx);
          }
        }),
      },
      child: Segmented<TodayMode>(
        key: const ValueKey('today-calendar-switch'),
        value: mode,
        options: const [
          SegmentOption(
            value: TodayMode.day,
            label: 'Today',
            key: ValueKey('switch-day'),
          ),
          SegmentOption(
            value: TodayMode.calendar,
            label: 'Calendar',
            key: ValueKey('switch-calendar'),
          ),
        ],
        intent: (v) => _SwitchTodayModeIntent(v),
      ),
    );
  }
}

class _MobileBackIntent extends Intent {
  const _MobileBackIntent();
}

class _OpenMobileSearchIntent extends Intent {
  const _OpenMobileSearchIntent();
}

/// Consistent bar-free mobile top bar:
/// Left: `☰` (fullscreen sidebar overlay) + optional `←` Back
/// Center: `Day | Calendar` switch or compact page title
/// Right: optional extra actions + `🔍` Search + `✦` context-aware Agent
class MobileShellBar extends StatelessWidget {
  const MobileShellBar({
    super.key,
    required this.onTodayOrCalendar,
    required this.center,
    this.currentPageId,
    this.showBack = false,
    this.onBack,
    this.extraRight = const [],
    this.scrolled = false,
  });

  final bool onTodayOrCalendar;
  final String? currentPageId;
  final bool showBack;
  final VoidCallback? onBack;
  final Widget center;
  final List<Widget> extraRight;
  final bool scrolled;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Actions(
      actions: {
        _MobileBackIntent: IntentAction<_MobileBackIntent>(
          (_, ctx) {
            if (onBack != null) {
              onBack!();
            } else {
              Navigator.of(ctx).maybePop();
            }
          },
          enabled: (_) => showBack,
        ),
        _OpenMobileSearchIntent: IntentAction<_OpenMobileSearchIntent>(
          (_, ctx) => pushScreen<void>(
            ctx,
            (_) => const SearchScreen(),
            name: '/search',
          ),
        ),
      },
      child: Container(
        key: const ValueKey('mobile-top-bar'),
        height: Layout.topbarHeight,
        decoration: BoxDecoration(
          color: c.bgPrimary,
          border: Border(
            bottom: BorderSide(color: scrolled ? c.borderSubtle : kTransparent),
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: Space.xs),
        child: Row(
          children: [
            IconBtnX(
              Ix.menu,
              key: const ValueKey('mobile-sidebar-open'),
              onTap: () => unawaited(
                openMobileSidebar(
                  context,
                  onTodayOrCalendar: onTodayOrCalendar,
                  currentPageId: currentPageId,
                ),
              ),
              size: ControlSize.xl,
              glyph: IconSize.lg,
              color: c.iconPrimary,
              semanticLabel: 'Open sidebar',
            ),
            if (showBack)
              Button.icon(
                Ico.chevronLeft,
                key: const ValueKey('back'),
                intent: const _MobileBackIntent(),
                size: ControlSize.xl,
                glyph: IconSize.xl,
                color: c.iconPrimary,
                semanticLabel: 'Back',
              ),
            const Gap(Space.xs),
            Expanded(child: center),
            ...extraRight,
            Button.icon(
              Ico.search,
              key: const ValueKey('mobile-search-btn'),
              intent: const _OpenMobileSearchIntent(),
              size: ControlSize.xl,
              glyph: IconSize.lg,
              color: c.iconPrimary,
              semanticLabel: 'Search',
            ),
            const AddonHeaderActions(),
          ],
        ),
      ),
    );
  }
}
