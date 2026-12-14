/// Build-time config: `flutter run --dart-define-from-file=env.json`
/// (see env.example.json). Anon key only, never the service-role key.
class Config {
  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');
  static const apiUrl = String.fromEnvironment('API_URL');
  static const webUrl = String.fromEnvironment('WEB_URL',
      defaultValue: 'https://app.converse360.example');

  /// Shown on More and attached to support tickets. N-09: it was typed in
  /// two places and both said 1.6.1 on build 1.6.4. Kept equal to
  /// pubspec.yaml's `version:` by a test (qa_retest_164_test.dart).
  static const appVersion = '1.6.5';

  static bool get isSet =>
      supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty && apiUrl.isNotEmpty;
}
