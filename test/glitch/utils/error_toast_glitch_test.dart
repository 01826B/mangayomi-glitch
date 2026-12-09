import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/services/crash_report.dart';
import 'package:mangayomi/utils/error_toast.dart';

void main() {
  setUp(CrashReports.resetForTest);
  tearDown(CrashReports.resetForTest);

  test('source detail is redacted without changing the fingerprint', () {
    final error = StateError('fetch failed');
    recordError(
      error,
      source: 'fetch_sources_list',
      detail:
          'Source: Demo (ja, dalvik) https://example.test/private?token=secret',
    );
    final report = CrashReports.latest!;
    expect(report.error, contains('Source: Demo (ja, dalvik)'));
    expect(report.error, isNot(contains('secret')));
    expect(fingerprintOf(report.error), fingerprintOf(error));
  });
}
