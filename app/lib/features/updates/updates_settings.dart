// The Updates settings section (Windows only) and the sidebar's "Update
// ready" row, which opens a small panel with the version, its release
// notes and "Restart to update". State: UpdateController.

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../ui/app_name.dart';
import '../../ui/ui.dart';
import '../settings/settings_kit.dart';
import 'update_controller.dart';

/// Whether the Updates section and indicator exist on this device.
bool updatesAvailableHere() =>
    defaultTargetPlatform == TargetPlatform.windows && UpdateController.current != null;

String _two(int n) => n.toString().padLeft(2, '0');

String _checkedAt(DateTime t, DateTime now) {
  final time = '${_two(t.hour)}:${_two(t.minute)}';
  if (t.year == now.year && t.month == now.month && t.day == now.day) return 'today at $time';
  return '${t.year}-${_two(t.month)}-${_two(t.day)} $time';
}

String _version(String tag) => tag.startsWith('v') ? tag.substring(1) : tag;

String _channel(String tag) {
  if (tag.isEmpty) return 'Development build';
  if (isNightlyTag(tag)) return 'Nightly';
  return tag.contains('-') ? 'Pre-release' : 'Release';
}

/// The one-line status for [u].
String updateStatusText(UpdateController u, {DateTime? now}) {
  final r = u.release;
  return switch (u.phase) {
    UpdatePhase.development => 'Development build: updates are off.',
    UpdatePhase.idle => u.checkedAt == null ? 'Not checked yet.' : 'Checked ${_checkedAt(u.checkedAt!, now ?? u.now())}.',
    UpdatePhase.checking => 'Checking for updates…',
    UpdatePhase.upToDate => 'Up to date. Checked ${_checkedAt(u.checkedAt!, now ?? u.now())}.',
    UpdatePhase.available => 'Version ${_version(r!.tag)} is available.',
    UpdatePhase.downloading => u.progress == null
        ? 'Downloading version ${_version(r!.tag)}…'
        : 'Downloading version ${_version(r!.tag)}… ${(u.progress! * 100).round()}%',
    UpdatePhase.ready => 'Version ${_version(r!.tag)} is ready to install.',
    UpdatePhase.installing => 'Starting the installer…',
  };
}

Future<void> _openNotes(String url) async {
  final uri = Uri.tryParse(url);
  if (uri == null || !uri.isScheme('https')) return;
  await launchUrl(uri, mode: LaunchMode.externalApplication);
}

class UpdatesBody extends StatelessWidget {
  const UpdatesBody({super.key, this.embedded = false});

  /// Shown on the About page under the version: a section heading, and the
  /// version row names the installed build.
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final u = UpdateController.current;
    if (u == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: Listenable.merge([u, u.settings]),
      builder: (context, _) => _body(context, u),
    );
  }

  Widget _body(BuildContext context, UpdateController u) {
    final s = u.settings;
    final r = u.release;
    Widget? action;
    if (u.phase == UpdatePhase.available) {
      action = Button.primary(label: 'Download', key: const ValueKey('updates-download'), intent: Run(u.download));
    } else if (u.phase == UpdatePhase.ready) {
      action = Button.primary(label: 'Restart to update', key: const ValueKey('updates-install'), intent: Run(u.install));
    }
    return SSection(
      title: 'Updates',
      children: [
        SRow(
          label: embedded ? 'Installed build' : 'Version',
          desc: u.enabled ? '$appName ${_version(u.currentTag)} · ${_channel(u.currentTag)}' : '$appName · Development build',
        ),
        SRow(
          label: 'Include nightly builds',
          desc: 'Daily builds of the latest changes. Less tested than releases.',
          scope: 'Windows',
          control: SSwitch(
            key: const ValueKey('updates-nightly'),
            label: 'Include nightly builds',
            value: s.updatesIncludeNightly,
            onChanged: u.enabled
                ? (on) {
                    s.update((s) => s.updatesIncludeNightly = on);
                    u.check();
                  }
                : null,
          ),
        ),
        SRow(
          label: 'Download updates automatically',
          desc: 'Updates download in the background. They install only when you choose.',
          control: SSwitch(
            key: const ValueKey('updates-auto-download'),
            label: 'Download updates automatically',
            value: s.updatesAutoDownload,
            onChanged: u.enabled ? (on) => s.update((s) => s.updatesAutoDownload = on) : null,
          ),
        ),
        SRow(
          label: 'Status',
          desc: updateStatusText(u),
          control: Button.secondary(
            label: 'Check now',
            key: const ValueKey('updates-check-now'),
            intent: Run(u.enabled && !u.busy ? u.check : null),
          ),
        ),
        if (r != null && action != null)
          SRow(
            label: '${r.nightly ? 'Nightly' : 'Version'} ${_version(r.tag)}',
            desc: 'Published ${r.publishedAt.length >= 10 ? r.publishedAt.substring(0, 10) : r.publishedAt}.',
            control: Row(mainAxisSize: MainAxisSize.min, children: [
              if (r.notesUrl.isNotEmpty) ...[
                Button.quiet(label: 'Release notes', key: const ValueKey('updates-notes'), intent: Run(() => _openNotes(r.notesUrl))),
                const Gap(Space.sm),
              ],
              action,
            ]),
          ),
        if (u.problem != null && u.phase != UpdatePhase.development)
          Padding(
            padding: const EdgeInsets.only(top: Space.sm),
            child: Text(u.problem!, key: const ValueKey('updates-problem'), style: sHint(context)),
          ),
      ],
    );
  }
}

/// The sidebar row shown while an update is downloaded and ready.
class UpdateRailRow extends StatelessWidget {
  const UpdateRailRow({super.key});

  @override
  Widget build(BuildContext context) {
    final u = UpdateController.current;
    if (u == null || defaultTargetPlatform != TargetPlatform.windows) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: u,
      builder: (context, _) {
        if (!u.ready) return const SizedBox.shrink();
        final c = context.colors;
        return Padding(
          padding: const EdgeInsets.fromLTRB(Space.sm, Space.xxs, Space.sm, 0),
          child: AppTooltip(
            label: 'Version ${_version(u.release!.tag)} is ready to install',
            child: Hover(
              key: const ValueKey('update-ready-row'),
              onTap: () => showUpdateReady(context, u),
              borderRadius: Radii.ctl,
              hoverColor: c.darkRail2.withValues(alpha: Alpha.muted),
              padding: const EdgeInsets.symmetric(horizontal: Space.sm),
              child: SizedBox(
                height: Layout.sidebarRowHeight - 2,
                child: Row(children: [
                  Container(
                    width: Sizes.dot,
                    height: Sizes.dot,
                    decoration: BlockDecoration(color: c.accent, borderRadius: BorderRadius.circular(Radii.sm)),
                  ),
                  const Gap(Space.md),
                  Expanded(
                    child: Text('Update ready', maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(context.type.ui, c.darkRailInk, weight: Weight.regular)),
                  ),
                ]),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The panel behind the "Update ready" row.
Future<void> showUpdateReady(BuildContext context, UpdateController u) => showModalPanel<void>(
      context,
      (_) => _UpdateReadyBox(u: u),
      width: SmallPanels.update,
      shrink: true,
    );

class _OpenReleaseNotesIntent extends ValueIntent {
  const _OpenReleaseNotesIntent(this.url);
  final String url;

  @override
  List<Object?> get props => [url];
}

class _InstallUpdateIntent extends Intent {
  const _InstallUpdateIntent();
}

class _UpdateReadyBox extends StatelessWidget {
  const _UpdateReadyBox({required this.u});
  final UpdateController u;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final ty = context.type;
    return ListenableBuilder(
      listenable: u,
      builder: (context, _) {
        final r = u.release;
        return Actions(
          actions: {
            _OpenReleaseNotesIntent: IntentAction<_OpenReleaseNotesIntent>(
              (intent, _) => _openNotes(intent.url),
            ),
            _InstallUpdateIntent: IntentAction<_InstallUpdateIntent>(
              (_, _) => u.install(),
              enabled: (_) => u.ready,
            ),
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Space.xl, Space.xl, Space.xl, Space.lg),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('Update ready', textAlign: TextAlign.center, style: tsDisplay(context.type.h3, c.textPrimary, weight: Weight.display)),
              const Gap(Space.xs),
              Text(
                r == null
                    ? updateStatusText(u)
                    : '$appName ${_version(r.tag)} is downloaded and verified. $appName closes, the installer runs, then $appName opens again.',
                textAlign: TextAlign.center,
                style: ts(ty.uiSmall, c.textSecondary, weight: Weight.regular),
              ),
              if (r != null && r.notesUrl.isNotEmpty) ...[
                const Gap(Space.sm),
                Center(
                  child: Button.quiet(label: 'Release notes', key: const ValueKey('update-ready-notes'), intent: _OpenReleaseNotesIntent(r.notesUrl)),
                ),
              ],
              if (u.problem != null && u.phase == UpdatePhase.available) ...[
                const Gap(Space.sm),
                Text(u.problem!, textAlign: TextAlign.center, style: ts(ty.uiSmall, c.inlineCodeText, weight: Weight.regular)),
              ],
              const Gap(Space.lg),
              Button.primary(
                key: const ValueKey('update-ready-install'),
                label: u.phase == UpdatePhase.installing ? 'Starting…' : 'Restart to update',
                intent: const _InstallUpdateIntent(),
                expand: true,
              ),
              const Gap(Space.sm),
              const Button.secondary(key: ValueKey('update-ready-later'), label: 'Later', intent: DismissIntent(), expand: true),
            ]),
          ),
        );
      },
    );
  }
}
