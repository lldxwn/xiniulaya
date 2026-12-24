import 'package:flutter_test/flutter_test.dart';
import 'package:xmly_flutter/services/playback_policy.dart';

void main() {
  PlaybackSettings outroSettings() =>
      PlaybackSettings.resolve(const {'skipOutroSeconds': 30});

  test('片尾跳过在整集中段拖动后依然生效', () {
    final policy = PlaybackPolicy();
    policy.start(duration: 100, settings: outroSettings());
    policy.manualSeek(40);
    policy.observe(40, duration: 100, allowCompletion: true);
    expect(policy.observe(70, duration: 100, allowCompletion: true), isTrue);
  });

  test('手动拖进片尾区间后不会立即切集', () {
    final policy = PlaybackPolicy();
    policy.start(duration: 100, settings: outroSettings());
    policy.manualSeek(80);
    expect(policy.observe(81, duration: 100, allowCompletion: true), isFalse);
    expect(policy.observe(100, duration: 100, allowCompletion: true), isTrue);
  });
}
