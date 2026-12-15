import 'package:flutter_test/flutter_test.dart';
import 'package:voxbar/services/diagnostics_service.dart';

void main() {
  test('keys and tokens never reach the log', () {
    expect(
      DiagnosticsService.redact(
        'GET https://api.x.com/v1/listen?model=nova&api_key=abc123&lang=en',
      ),
      'GET https://api.x.com/v1/listen?model=nova&api_key=[redacted]&lang=en',
    );
    expect(
      DiagnosticsService.redact('Authorization: Bearer eyJhbGciOi.payload.sig'),
      'Authorization: Bearer [redacted]',
    );
    expect(
      DiagnosticsService.redact('failed with key sk-proj-ABCDEFGHIJKLMNOP'),
      'failed with key [redacted]',
    );
    // Ordinary text is left alone.
    expect(
      DiagnosticsService.redact('Segment transcribed via ffi-crispasr'),
      'Segment transcribed via ffi-crispasr',
    );

    final d = DiagnosticsService(enableFileLogging: false);
    addTearDown(d.dispose);
    d.warn('stt', 'HTTP 401', data: {'url': 'https://h/x?token=s3cret'});
    expect(d.entries.last.data['url'], 'https://h/x?token=[redacted]');
  });
}
