// A sync failure for people: one plain sentence saying what failed, with the
// core's raw message under it in smaller text.

import 'package:flutter/widgets.dart';

import '../../ui/ui.dart';

/// What failed, from a raw sync or hub message (`vault_sync::SyncError`).
String syncErrorSentence(String raw) {
  if (raw.contains('device-key.json')) return "Scratch couldn't save this device's key.";
  if (raw.startsWith('Could not start the hub')) return "Scratch couldn't start the hub on this computer.";
  if (raw.startsWith('hub connection')) return "Scratch couldn't reach the hub.";
  if (RegExp(r'^(page|attachment) \S+ could not be synced: ').hasMatch(raw)) {
    return "Some pages or files couldn't sync yet. Scratch keeps trying.";
  }
  if (raw.startsWith('hub answered 409') && raw.contains('already paired')) return 'The hub already knows this device.';
  if (raw.startsWith('hub answered 401') || raw.startsWith('hub answered 403')) return 'The hub refused this device.';
  if (raw.startsWith('hub answered')) return 'The hub reported a problem.';
  if (raw.startsWith('sync protocol')) return "Scratch couldn't read the hub's reply.";
  if (raw.startsWith('vault:')) return "Scratch couldn't read or write your notes while syncing.";
  if (raw.startsWith('io:')) return "Scratch couldn't read or write a file while syncing.";
  return 'Sync failed.';
}

/// The raw message, small, under its sentence.
class SyncErrorDetail extends StatelessWidget {
  const SyncErrorDetail(this.raw, {super.key});
  final String raw;

  @override
  Widget build(BuildContext context) => Text(raw,
      key: const ValueKey('sync-error-detail'),
      style: ts(context.type.caption, context.colors.textTertiary, weight: Weight.regular));
}

/// [syncErrorSentence] of [raw], then [raw].
class SyncErrorText extends StatelessWidget {
  const SyncErrorText(this.raw, {super.key, this.messageKey, required this.color});
  final String raw;
  final Key? messageKey;
  final Color color;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(syncErrorSentence(raw), key: messageKey, style: ts(context.type.ui, color, weight: Weight.regular)),
        const Gap(Space.xxs),
        SyncErrorDetail(raw),
      ]);
}
