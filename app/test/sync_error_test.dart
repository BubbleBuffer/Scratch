// The plain sentence shown for a raw sync or hub message.

import 'package:flutter_test/flutter_test.dart';
import 'package:notes_app/features/sync/sync_error.dart';

void main() {
  test('each raw message gets its sentence', () {
    const pending = "Some pages or files couldn't sync yet. Scratch keeps trying.";
    const cases = {
      'page p1 could not be synced: hub answered 500: boom': pending,
      'attachment 9f2a could not be synced: io: disk full': pending,
      'page p1 could not be synced: x; attachment 9f2a could not be synced: y': pending,
      'hub answered 409: this device is already paired as "Phone". Remove that device on the hub': 'The hub already knows this device.',
      'hub answered 409: conflict': 'The hub reported a problem.',
      'hub answered 401: unknown token': 'The hub refused this device.',
    };
    for (final MapEntry(key: raw, value: sentence) in cases.entries) {
      expect(syncErrorSentence(raw), sentence, reason: raw);
    }
  });
}
