import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'data.dart';
import 'data_c2.dart';
import 'data_more.dart';
import 'data_ops.dart';

/// Re-reads the lists and counters when the app returns to the foreground
/// (QA-25). A realtime channel does not deliver what happened while the
/// phone was asleep, and `broadcasts` has no realtime at all, so without this
/// a counter stayed stale until somebody pulled to refresh. Invalidating an
/// autoDispose provider nobody is watching is free: it is simply not re-read
/// until a screen asks for it.
final resumeRefreshProvider = Provider<void>((ref) {
  final life = AppLifecycleListener(onResume: () {
    ref.invalidate(conversationsProvider);
    ref.invalidate(contactsProvider);
    ref.invalidate(broadcastsProvider);
    ref.invalidate(pendingApprovalsProvider);
    ref.invalidate(notificationsProvider);
    ref.invalidate(teamProvider);
    ref.invalidate(assignmentLoadProvider);
    ref.invalidate(ticketsProvider);
  });
  ref.onDispose(life.dispose);
});
