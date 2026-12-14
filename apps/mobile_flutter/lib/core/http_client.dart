import 'package:http/http.dart' as http;

/// Every request the app makes (Supabase and apps/api) goes through this.
///
/// 1.6.4 retest ("No connection" late or never): with Wi-Fi and data off,
/// a request could wait minutes before failing. Turning the network off does
/// not close a pooled keep-alive socket, so the next request is written into
/// a dead connection and waits for TCP to give up. A connect timeout does not
/// cover that; a deadline on the response does.
///
/// The deadline is on [send], i.e. until the response HEADERS arrive. A file
/// upload has to finish sending its body before that, so uploads get longer.
class DeadlineClient extends http.BaseClient {
  DeadlineClient([http.Client? inner]) : _inner = inner ?? http.Client();
  final http.Client _inner;

  static const normal = Duration(seconds: 20);
  static const transfer = Duration(minutes: 2);

  /// Pure, for tests: how long [r] may take to answer.
  static Duration deadlineFor(http.BaseRequest r) =>
      (r.contentLength ?? 0) > 256 * 1024 ||
          r.url.path.contains('/storage/v1/object')
      ? transfer
      : normal;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _inner.send(request).timeout(deadlineFor(request));

  @override
  void close() => _inner.close();
}

final appHttpClient = DeadlineClient();

/// Riverpod 3 retries a failed provider by itself, up to 10 times with
/// backoff, and the screen shows a spinner the whole time. Offline, that is
/// the other half of "a spinner for minutes, then No connection". Every list
/// in the app already offers pull to refresh or "Try again", re-reads on
/// return to the foreground, and re-reads on realtime changes, so a failure
/// is shown at once and retried when the person (or the network) asks.
Duration? noAutoRetry(int retryCount, Object error) => null;
