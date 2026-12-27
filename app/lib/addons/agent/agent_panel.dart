import 'navigation.dart';
import '../../services/addon_services.dart';

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../state/app_state.dart';
import '../../state/pages_store.dart';
import '../../state/ui_state.dart';
import '../../ui/ui.dart';
import 'agent_screen.dart';
import 'scratch_chat_pane.dart';
import 'agent_store.dart';

/// One dock outside page routes. A presentation navigator supplies the shared
/// chat's popovers; actual page navigation uses the root page-stack navigator.
class AgentPanelShell extends StatefulWidget {
  const AgentPanelShell({super.key, required this.child});
  final Widget child;
  @override
  State<AgentPanelShell> createState() => _AgentPanelShellState();
}

class _AgentPanelShellState extends State<AgentPanelShell> {
  AgentStore? _store;
  AppState? _app;
  StreamSubscription<AgentUiAction>? _actions;
  final _presentation = GlobalKey<NavigatorState>();
  bool _restored = false;
  bool _hadSession = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.maybeOf(context);
    if (identical(app, _app)) return;
    _store?.removeListener(_rememberSession);
    _store?.removeHostSwitchConfirm(_confirmSwitch);
    unawaited(_actions?.cancel());
    _app = app;
    _store = app == null ? null : AgentStore.of(app);
    _store?.addListener(_rememberSession);
    _store?.addHostSwitchConfirm(_confirmSwitch);
    _actions = _store?.uiActions.listen(_action);
    _restored = false;
    _hadSession = false;
  }

  void _rememberSession() {
    final app = _app, store = _store;
    if (app == null || store == null) return;
    if (store.openId != null) _hadSession = true;
    if ((_restored || _hadSession) && app.ui.agentSessionId != store.openId) {
      app.ui
        ..agentSessionId = store.openId
        ..changed();
    }
    if (mounted) setState(() {});
  }

  Future<void> _restoreSession() async {
    if (_restored) return;
    _restored = true;
    final app = _app!, store = _store!;
    final remembered = app.ui.agentSessionId;
    await store.ensureOpen();
    if (!mounted || !identical(store, _store)) return;
    if (store.openId == null) {
      final id = store.sessions.any((s) => s.id == remembered)
          ? remembered
          : store.sessions.isEmpty
          ? null
          : store.sessions.first.id;
      if (id != null) await store.openSession(id);
    }
    _rememberSession();
  }

  Future<void> _action(AgentUiAction action) async {
    final store = _store, app = _app;
    if (!mounted ||
        store == null ||
        app == null ||
        action.sessionId != store.visibleSessionId) {
      return;
    }
    final stack = PageStackScope.of(context);
    final route = stack.currentRoute;
    final agentRoute = route?.settings.name == agentRouteName;
    // Covered, closed and unrelated sessions cannot move the editor.
    if (!agentRoute &&
        (!app.ui.agentPanelOpen ||
            context.sizeClass.isCompact ||
            (route != null && !route.isFirst && stack.idOf(route) == null))) {
      return;
    }
    try {
      final page = await app.vault.loadPage(action.pageId);
      if (!mounted ||
          page.inTrash ||
          action.sessionId != store.visibleSessionId) {
        return;
      }
      final current = stack.currentRoute;
      if (current?.settings.name != agentRouteName &&
          (!app.ui.agentPanelOpen ||
              context.sizeClass.isCompact ||
              (current != null &&
                  !current.isFirst &&
                  stack.idOf(current) == null))) {
        return;
      }
      final target = stack.navigator?.overlay?.context;
      if (target == null || !target.mounted) return;
      if (context.sizeClass.isCompact) {
        _mobileNotice(
          target,
          displayTitle(page.title, firstLine: PageMeta.of(page).firstLine),
          () => unawaited(
            openAgentPage(
              target,
              action.pageId,
              page.title,
              blocks: action.blockIds,
              sessionId: action.sessionId,
            ),
          ),
        );
      } else {
        await openAgentPage(
          target,
          action.pageId,
          page.title,
          blocks: action.blockIds,
          sessionId: action.sessionId,
        );
      }
    } catch (_) {
      // A stale or removed page target does not disrupt the conversation.
    }
  }

  Future<bool> _confirmSwitch(AgentHost from) =>
      confirmHostSwitch(context, from);

  @override
  void dispose() {
    _store?.removeListener(_rememberSession);
    _store?.removeHostSwitchConfirm(_confirmSwitch);
    unawaited(_actions?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = _app, store = _store;
    if (app == null || store == null) return widget.child;
    return ListenableBuilder(
      listenable: app.ui,
      builder: (context, _) {
        final stack = PageStackScope.of(context);
        final show =
            !context.sizeClass.isCompact &&
            store.enabled &&
            app.ui.agentPanelOpen &&
            !stack.routes.any((r) => r.settings.name == agentRouteName);
        if (show && !_restored) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) unawaited(_restoreSession());
          });
        }
        return CallbackShortcuts(
          bindings: {
            platformActivator(
              const SingleActivator(LogicalKeyboardKey.keyJ, control: true),
            ): () =>
                unawaited(toggleAgentPanel(context)),
          },
          child: Navigator(
            key: _presentation,
            onGenerateRoute: (_) => PageRouteBuilder<void>(
              pageBuilder: (_, _, _) => ListenableBuilder(
                listenable: Listenable.merge([app.ui, stack, store]),
                builder: (context, _) {
                  final dock =
                      !context.sizeClass.isCompact &&
                      store.enabled &&
                      app.ui.agentPanelOpen &&
                      !stack.routes.any(
                        (r) => r.settings.name == agentRouteName,
                      );
                  return Row(
                    children: [
                      Expanded(child: widget.child),
                      if (dock)
                        SizedBox(
                          width: app.ui.agentPanelWidth,
                          child: AgentPanel(store: store),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}

class AgentPanelToggle extends StatelessWidget {
  const AgentPanelToggle({super.key});
  @override
  Widget build(BuildContext context) {
    final app = AppScope.maybeOf(context);
    if (app == null) return const SizedBox.shrink();
    final store = AgentStore.of(app);
    final mobile = context.sizeClass.isCompact;
    return ListenableBuilder(
      listenable: Listenable.merge([app.ui, store]),
      builder: (context, _) {
        if (!store.enabled) return const SizedBox.shrink();
        return Actions(
          actions: {
            _ToggleAgentPanelIntent: IntentAction<_ToggleAgentPanelIntent>(
              (_, ctx) => unawaited(toggleAgentPanel(ctx)),
            ),
          },
          child: Button.icon(
            Ico.sparkles,
            key: const ValueKey('agent-panel-toggle'),
            size: mobile ? ControlSize.xl : ControlSize.sm,
            glyph: IconSize.lg,
            semanticLabel: mobile
                ? 'Open agent'
                : 'Toggle agent panel (${shortcutHint('Ctrl+J')})',
            tooltip: mobile ? 'Open agent' : 'Toggle agent panel',
            command: 'agent.open',
            selected: !mobile && app.ui.agentPanelOpen,
            intent: const _ToggleAgentPanelIntent(),
          ),
        );
      },
    );
  }
}

class AgentPanel extends StatelessWidget {
  const AgentPanel({super.key, required this.store});
  final AgentStore store;

  Future<void> _sessions(BuildContext context) async {
    final selected = await showPopover<String>(
      context,
      globalRectOf(context),
      (menu) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: (MediaQuery.sizeOf(menu).height - 32).clamp(120.0, 480.0),
        ),
        child: SingleChildScrollView(
          child: MenuList(
            width: AgentLayout.sessionMenu,
            children: [
              for (final s in store.sessions)
                MenuItem(
                  key: ValueKey('agent-panel-session-${s.id}'),
                  label: s.title.trim().isEmpty
                      ? 'Untitled chat'
                      : store.displaySessionTitle(s.id, s.title),
                  selected: store.openId == s.id,
                  intent: PickIntent<String>(s.id),
                ),
              if (store.sessions.isNotEmpty) const MenuSeparator(),
              MenuItem(
                key: const ValueKey('agent-panel-new-chat'),
                label: 'New chat',
                icon: Ico.plus,
                intent: const PickIntent<String>(''),
              ),
            ],
          ),
        ),
      ),
    );
    if (selected == null) return;
    if (selected.isEmpty) {
      await store.newChat();
    } else {
      await store.openSession(selected);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final ui = context.app.ui;
    return Actions(
      actions: {
        _OpenFullAgentIntent: IntentAction<_OpenFullAgentIntent>(
          (_, ctx) => unawaited(openAgent(ctx)),
        ),
        _CloseAgentPanelIntent: IntentAction<_CloseAgentPanelIntent>(
          (_, _) {
            ui
              ..agentPanelOpen = false
              ..changed();
          },
        ),
      },
      child: DecoratedBox(
      key: const ValueKey('agent-panel'),
      decoration: BoxDecoration(
        color: c.bgPrimary,
        border: Border(left: BorderSide(color: c.border)),
      ),
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.only(left: Space.xs),
            child: Column(
              children: [
                SizedBox(
                  height: Layout.topbarHeight,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Space.sm),
                    child: Row(
                      children: [
                        Expanded(
                          child: Builder(
                            builder: (anchor) => Hover(
                              key: const ValueKey('agent-panel-sessions'),
                              onTap: () => _sessions(anchor),
                              radius: Radii.md,
                              padding: const EdgeInsets.symmetric(
                                horizontal: Space.xs,
                                vertical: Space.xs,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      store.displaySessionTitle(
                                        store.openId ?? '',
                                        store.state?.session.title ?? 'Agent',
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: ts(context.type.ui, c.textPrimary),
                                    ),
                                  ),
                                  Icon20(
                                    Ico.chevronDown,
                                    size: IconSize.xs,
                                    color: c.iconSecondary,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Button.icon(
                          Ico.duplicate,
                          key: const ValueKey('agent-panel-full'),
                          semanticLabel: 'Open full agent',
                          intent: const _OpenFullAgentIntent(),
                        ),
                        Button.icon(
                          Ico.close,
                          key: const ValueKey('agent-panel-close'),
                          semanticLabel: 'Close agent panel',
                          intent: const _CloseAgentPanelIntent(),
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(child: ScratchChatPane(store: store, panel: true)),
              ],
            ),
          ),
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: AgentLayout.resizeGrip,
            child: MouseRegion(
              cursor: SystemMouseCursors.resizeLeftRight,
              child: GestureDetector(
                key: const ValueKey('agent-panel-resize'),
                behavior: HitTestBehavior.opaque,
                onHorizontalDragUpdate: (details) {
                  ui.agentPanelWidth = (ui.agentPanelWidth - details.delta.dx)
                      .clamp(
                        UiState.minAgentPanelWidth,
                        UiState.maxAgentPanelWidth,
                      )
                      .toDouble();
                  ui.changed();
                },
              ),
            ),
          ),
        ],
      ),
    ),
    );
  }
}

void _mobileNotice(BuildContext context, String title, VoidCallback open) {
  final overlay = Overlay.of(context);
  late final OverlayEntry entry;
  var removed = false;
  void remove() {
    if (removed) return;
    removed = true;
    entry.remove();
    entry.dispose();
  }

  entry = OverlayEntry(
    builder: (context) => _MobileAgentNotice(
      title: title,
      open: () {
        remove();
        open();
      },
      remove: remove,
    ),
  );
  overlay.insert(entry);
}

class _MobileAgentNotice extends StatefulWidget {
  const _MobileAgentNotice({
    required this.title,
    required this.open,
    required this.remove,
  });
  final String title;
  final VoidCallback open, remove;
  @override
  State<_MobileAgentNotice> createState() => _MobileAgentNoticeState();
}

class _MobileAgentNoticeState extends State<_MobileAgentNotice> {
  late final Timer _timer;
  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(seconds: 5), widget.remove);
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Positioned(
    left: Space.lg,
    right: Space.lg,
    bottom: MediaQuery.viewInsetsOf(context).bottom + Space.xl,
    child: Actions(
      actions: {
        _OpenMobileAgentPageIntent: IntentAction<_OpenMobileAgentPageIntent>(
          (_, _) => widget.open(),
        ),
      },
      child: MenuSurface(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Space.lg, Space.sm, Space.sm, Space.sm),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Agent: ${displayTitle(widget.title)}',
                  key: const ValueKey('agent-page-notice'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: ts(context.type.ui, context.colors.textPrimary),
                ),
              ),
              Button.quiet(
                label: 'Open',
                key: const ValueKey('agent-page-notice-open'),
                intent: const _OpenMobileAgentPageIntent(),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _ToggleAgentPanelIntent extends Intent {
  const _ToggleAgentPanelIntent();
}

class _OpenFullAgentIntent extends Intent {
  const _OpenFullAgentIntent();
}

class _CloseAgentPanelIntent extends Intent {
  const _CloseAgentPanelIntent();
}

class _OpenMobileAgentPageIntent extends Intent {
  const _OpenMobileAgentPageIntent();
}
