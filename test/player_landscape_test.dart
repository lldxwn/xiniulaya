import 'package:flutter_test/flutter_test.dart';
import 'package:xmly_flutter/pages/player_panel.dart';

void main() {
  test('小尺寸横屏设备也使用左右横屏布局', () {
    expect(playerUsesLandscapeLayout(533, 320), isTrue);
    expect(playerUsesLandscapeLayout(480, 288), isTrue);
    expect(playerUsesLandscapeLayout(800, 400), isTrue);
  });

  test('竖屏与接近正方形的屏幕仍使用竖屏布局', () {
    expect(playerUsesLandscapeLayout(360, 640), isFalse);
    expect(playerUsesLandscapeLayout(320, 533), isFalse);
    expect(playerUsesLandscapeLayout(500, 480), isFalse);
    expect(playerUsesLandscapeLayout(0, 0), isFalse);
  });
}
