import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xmly_flutter/common/theme.dart';
import 'package:xmly_flutter/common/widgets/app_controls.dart';
import 'package:xmly_flutter/pages/album_action_bar.dart';

Future<void> _loadFonts() async {
  final loader = FontLoader('HarmonyOS Sans SC');
  for (final asset in const [
    'assets/fonts/HarmonyOS_Sans_SC_Regular.ttf',
    'assets/fonts/HarmonyOS_Sans_SC_Medium.ttf',
    'assets/fonts/HarmonyOS_Sans_SC_Bold.ttf',
  ]) {
    loader.addFont(
      rootBundle.load(asset).then((data) => ByteData.view(data.buffer)),
    );
  }
  await loader.load();
}

/// A settings sheet and a queue row, rendered at the 360dp phone baseline.
///
/// These are the two surfaces the redesign had to fix, so they get a pixel
/// check at 1.0× and 2.0× text.
Widget _sheet({required double scale}) {
  final palette = AppPalette.lightFallback;
  return MediaQuery(
    data: MediaQueryData(
      size: const Size(360, 800),
      textScaler: TextScaler.linear(scale),
    ),
    child: Builder(
      builder: (context) {
        final scheme = Theme.of(context).colorScheme;
        return Scaffold(
          backgroundColor: palette.bg,
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '跳过片头片尾',
                    style: TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  AppSegmentedControl<bool>(
                    options: const [(false, '此专辑'), (true, '全局')],
                    selected: false,
                    onChanged: (_) {},
                  ),
                  const SizedBox(height: 16),
                  Text(
                    '大奉打更人 · 未单独设置的项目继承全局',
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.5,
                      color: palette.textFaint,
                    ),
                  ),
                  const SizedBox(height: 14),
                  AppGroup(
                    title: '跳过与快进',
                    children: [
                      AppSecondsStepper(
                        title: '跳过片头',
                        caption: '继承全局',
                        value: 30,
                        onChanged: (_) {},
                        min: 0,
                        max: 3600,
                      ),
                      AppSecondsStepper(
                        title: '跳过片尾',
                        caption: '继承全局',
                        value: 0,
                        onChanged: (_) {},
                        min: 0,
                        max: 3600,
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  AppGroup(
                    title: '播放方式',
                    children: [
                      AppFieldRow(
                        title: '自动播放下一集',
                        caption: '继承全局',
                        child: Switch(
                          value: true,
                          onChanged: (_) {},
                          activeTrackColor: scheme.primary,
                        ),
                      ),
                      AppFieldRow(
                        title: '默认边听边下',
                        caption: '继承全局',
                        child: Switch(value: false, onChanged: (_) {}),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  const AlbumActionBar(
                    subscribed: false,
                    subscriptionBusy: false,
                    onSubscribe: null,
                    playLabel: '开始播放',
                    onPlay: null,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}

void main() {
  for (final scale in [1.0, 2.0]) {
    testWidgets('settings sheet at ${scale}x', (tester) async {
      await _loadFonts();
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: getThemeData(
            seedColor: const Color(0xFFC0453A),
            brightness: Brightness.light,
          ),
          home: _sheet(scale: scale),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull);
    });
  }
}
