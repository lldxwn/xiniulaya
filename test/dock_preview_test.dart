import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xmly_flutter/common/theme.dart';
import 'package:xmly_flutter/common/widgets/app_glass_dock.dart';
import 'package:xmly_flutter/common/widgets/app_segmented_tabs.dart';
import 'package:xmly_flutter/common/widgets/playback_action_button.dart';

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

void main() {
  testWidgets('dock + tabs layout', (tester) async {
    await _loadFonts();
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: getThemeData(
          seedColor: const Color(0xFFC4553B),
          brightness: Brightness.light,
        ),
        home: RepaintBoundary(
          key: const Key('preview'),
          child: Scaffold(
            body: Stack(
              children: [
                ListView(
                  padding: const EdgeInsets.fromLTRB(16, 60, 16, 200),
                  children: [
                    const Text(
                      '深夜书房',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 12),
                    for (final color in const [
                      Color(0xFF8C5A3C),
                      Color(0xFF3B5C6B),
                      Color(0xFF6B4A5C),
                      Color(0xFF4A6B4F),
                      Color(0xFF8C5A3C),
                      Color(0xFF3B5C6B),
                    ])
                      Container(
                        height: 64,
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color: color,
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                  ],
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  top: 8,
                  child: ValueListenableBuilder<double>(
                    valueListenable: ValueNotifier(0.4),
                    builder: (_, value, _) => AppSegmentedTabs(
                      labels: const ['推荐', '分类', '排行'],
                      progress: value,
                      selected: 0,
                      onSelected: (_) {},
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: AppGlassDock(
                    leading: AppDockDestination(
                      label: '发现',
                      icon: 'i-explore',
                      selected: true,
                      onTap: () {},
                    ),
                    trailing: AppDockDestination(
                      label: '书架',
                      icon: 'i-shelf',
                      selected: false,
                      onTap: () {},
                    ),
                    onPlayer: () {},
                    playerKey: GlobalKey(),
                    trackTitle: '第 12 集 · 雨夜里的旧书店',
                    playing: true,
                    progress: .62,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
  });

  testWidgets('dock, tabs and tool grid survive 2.0x text', (tester) async {
    await _loadFonts();
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: getThemeData(
          seedColor: const Color(0xFFC4553B),
          brightness: Brightness.light,
        ),
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(360, 800),
            textScaler: TextScaler.linear(2),
          ),
          child: Scaffold(
            body: Column(
              children: [
                AppSegmentedTabs(
                  labels: const ['听更新', '订阅', '历史', '收藏', '书签'],
                  progress: 0,
                  selected: 0,
                  onSelected: (_) {},
                ),
                const SizedBox(height: 12),
                MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 1.3,
                  child: Row(
                    children: [
                      for (var i = 0; i < 4; i++)
                        Expanded(
                          child: SizedBox(
                            height: 72,
                            child: Center(
                              child: PlaybackActionButton(
                                width: 76,
                                height: 72,
                                icon: const Icon(Icons.bookmark_add_outlined),
                                label: '书签',
                                subLabel: i == 0 ? '倍速' : null,
                                onPressed: () {},
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const Spacer(),
                AppGlassDock(
                  leading: AppDockDestination(
                    label: '发现',
                    icon: 'i-explore',
                    selected: true,
                    onTap: () {},
                  ),
                  trailing: AppDockDestination(
                    label: '书架',
                    icon: 'i-shelf',
                    selected: false,
                    onTap: () {},
                  ),
                  onPlayer: () {},
                  playerKey: GlobalKey(),
                  trackTitle: '第 12 集 · 雨夜里的旧书店',
                  playing: false,
                  progress: .62,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);
    expect(tester.takeException(), isNull);
  });
}
