import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/autopay.dart';
import 'auth.dart';

const autopayPath = '/subscription/razorpay/autopay';

/// The active workspace's autopay state. Watches the workspace so switching
/// workspace refetches; the API resolves the row from the workspace OWNER,
/// never from anything this app sends.
final autopayProvider = FutureProvider.autoDispose<AutopayState?>((ref) async {
  final accountId = ref.watch(accountIdProvider);
  if (accountId == null) return null;
  final json = await ref.read(apiProvider).request('GET', autopayPath);
  return AutopayState.fromJson(Map<String, dynamic>.from(json as Map));
});
