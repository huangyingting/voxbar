import 'package:flutter_test/flutter_test.dart';
import 'package:voxbar/models/domain_models.dart';
import 'package:voxbar/services/echo_filter.dart';

TranscriptTurn _turn(String channel, int start, int end, String text) =>
    TranscriptTurn(
      id: '$channel$start',
      sessionId: 's',
      speakerId: channel == 'mic' ? 'sp_you' : 'sp_others',
      speakerName: channel == 'mic' ? 'You' : 'Others',
      startSeconds: start,
      endSeconds: end,
      text: text,
      channel: channel,
    );

void main() {
  test('the mic copy of the other side is an echo', () {
    final system = _turn(
      'system',
      4,
      9,
      'Hello everyone. Today we decided to ship the beta on Friday.',
    );
    expect(
      EchoFilter.isEcho(
        _turn(
          'mic',
          4,
          9,
          'hello everyone today we decided to ship the beta on friday',
        ),
        system,
      ),
      isTrue,
    );
    // Heard only in part, or a little late.
    expect(
      EchoFilter.isEcho(_turn('mic', 7, 10, 'ship the beta on Friday'), system),
      isTrue,
    );
    expect(
      EchoFilter.isEcho(
        _turn('mic', 4, 9, '大家好，今天我们决定周五发布测试版。'),
        _turn('system', 5, 9, '大家好今天我们决定周五发布测试版'),
      ),
      isTrue,
    );
  });

  test('the user answering is not an echo', () {
    final system = _turn('system', 4, 9, 'Can you ship the beta on Friday?');
    // Different words.
    expect(
      EchoFilter.isEcho(
        _turn('mic', 9, 11, 'Yes, Friday works for me.'),
        system,
      ),
      isFalse,
    );
    // Same words, but much later.
    expect(
      EchoFilter.isEcho(
        _turn('mic', 40, 44, 'Can you ship the beta on Friday?'),
        system,
      ),
      isFalse,
    );
    // The user's own words plus the echo: keep it.
    expect(
      EchoFilter.isEcho(
        _turn(
          'mic',
          4,
          14,
          'Can you ship the beta on Friday? I think we should wait for the '
              'security review to finish first.',
        ),
        system,
      ),
      isFalse,
    );
    // Short replies both sides say are kept.
    expect(
      EchoFilter.isEcho(
        _turn('mic', 30, 31, 'Thank you!'),
        _turn('system', 30, 31, 'Thank you.'),
      ),
      isFalse,
    );
    // Only a mic turn can be an echo of a system turn.
    expect(EchoFilter.isEcho(system, system), isFalse);
  });
}
