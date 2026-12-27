// The app's log in memory, for feedback reports. AppLog and the error hooks
// feed it.

import 'package:bb_app/bb_app.dart';

import '../core/clock.dart';
import '../core/paths.dart';

final appLog = LogBuffer(home: homeFolder, keepPaths: true, now: clockNow);
