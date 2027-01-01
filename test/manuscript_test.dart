import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xmly_flutter/api/xmly_crypto.dart';
import 'package:xmly_flutter/models/manuscript.dart';
import 'package:xmly_flutter/models/xmly_models.dart';
import 'package:xmly_flutter/pages/timed_manuscript_reader.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('定时文稿按时间排序并保留逐字时间轴', () {
    final manuscript = Manuscript.fromTimedJson([
      {
        'start': 3000,
        'end': 6000,
        'text': '第二段',
        'wordPieces': [
          {'word': '第二', 'start': 3000, 'end': 4500},
          {'word': '段', 'start': 4500, 'end': 6000},
        ],
      },
      {
        'start': 0,
        'end': 3000,
        'text': '第一段',
        'wordPieces': [
          {'word': '第一', 'start': 0, 'end': 1500},
          {'word': '段', 'start': 1500, 'end': 3000},
        ],
      },
    ]);
    expect(manuscript, isNotNull);
    expect(manuscript!.content, '第一段\n\n第二段');
    expect(manuscript.segments.length, 2);
    expect(manuscript.segments.first.text, '第一段');
    expect(manuscript.segments.first.words.first.text, '第一');
    expect(manuscript.segments.last.start, 3000);
  });

  test('空文稿返回空并拒绝无效时间', () {
    expect(Manuscript.fromTimedJson([]), isNull);
    expect(
      () => Manuscript.fromTimedJson([
        {'start': -1, 'end': 10, 'text': '错误'},
      ]),
      throwsA(isA<XmlyException>()),
    );
  });

  test('实时文稿定位当前段落并逐字推进', () {
    final manuscript = Manuscript.fromTimedJson([
      {
        'start': 0,
        'end': 3000,
        'text': '第一段',
        'wordPieces': [
          {'word': '第一', 'start': 0, 'end': 1500},
          {'word': '段', 'start': 1500, 'end': 3000},
        ],
      },
      {
        'start': 3000,
        'end': 6000,
        'text': '第二段',
        'wordPieces': [
          {'word': '第二', 'start': 3000, 'end': 4500},
          {'word': '段', 'start': 4500, 'end': 6000},
        ],
      },
    ])!;
    expect(manuscriptActiveIndex(manuscript, 0), 0);
    expect(manuscriptActiveIndex(manuscript, 2999), 0);
    expect(manuscriptActiveIndex(manuscript, 3000), 1);
    expect(manuscriptActiveIndex(manuscript, 9000), 1);
    final first = manuscript.segments.first;
    expect(manuscriptReadCharacters(first, 0), 0);
    expect(manuscriptReadCharacters(first, 750), 1);
    expect(manuscriptReadCharacters(first, 1499), 2);
    expect(manuscriptReadCharacters(first, 1500), 2);
    expect(manuscriptReadCharacters(first, 1501), 3);
    expect(manuscriptReadCharacters(first, 3000), 3);

    const plain = ManuscriptSegment(start: 0, end: 1000, text: 'abcdefgh');
    expect(manuscriptReadCharacters(plain, 0), 0);
    expect(manuscriptReadCharacters(plain, 500), 4);
    expect(manuscriptReadCharacters(plain, 1000), 8);
  });

  test('实时文稿按页面宽度拆成可视化单行而不是按段落显示', () {
    const text = '此后，辛弃疾赋闲在家二十多年，直到近年韩侂胄主政才被重新启用。如今，浙西录提点刑狱公事名叫...';
    const style = TextStyle(fontSize: 16, height: 1.5, letterSpacing: .1);
    final lines = manuscriptVisualLines(
      text: text,
      style: style,
      textScaler: TextScaler.noScaling,
      maxWidth: 320,
    );
    expect(lines.length, greaterThan(2));
    expect(
      lines.map((range) => text.substring(range.start, range.end)).join(),
      text,
    );
    for (final range in lines) {
      final painter = TextPainter(
        text: TextSpan(
          text: text.substring(range.start, range.end),
          style: style,
        ),
        textDirection: TextDirection.ltr,
        textScaler: TextScaler.noScaling,
        maxLines: 1,
      )..layout(maxWidth: 320);
      expect(painter.computeLineMetrics().length, 1);
      expect(painter.width, lessThanOrEqualTo(320));
      painter.dispose();
    }
  });

  test('全屏文稿行首点击映射到对应播放时间', () {
    final manuscript = Manuscript.fromTimedJson([
      {
        'start': 0,
        'end': 3000,
        'text': '第一段',
        'wordPieces': [
          {'word': '第一', 'start': 0, 'end': 1500},
          {'word': '段', 'start': 1500, 'end': 3000},
        ],
      },
    ])!;
    final segment = manuscript.segments.first;
    expect(manuscriptTimeForOffset(segment, 0), 0);
    expect(manuscriptTimeForOffset(segment, 1), 750);
    expect(manuscriptTimeForOffset(segment, 2), 1500);
    expect(manuscriptTimeForOffset(segment, 3), 3000);
  });

  testWidgets('全屏文稿按单行渲染并保持当前行居中', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final manuscript = Manuscript.fromTimedJson([
      {
        'start': 0,
        'end': 4000,
        'text': '此后辛弃疾赋闲在家二十多年直到近年韩侂胄主政才被重新启用如今浙西录提点刑狱公事名叫',
      },
      {'start': 4000, 'end': 8000, 'text': '只能一个人在冰冷潮湿的牢狱中度过漫长的夜晚等待明天清晨的到来'},
    ])!;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TimedManuscriptReader(
            manuscript: manuscript,
            position: 2000,
            onSeek: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('timedManuscriptScroll')), findsOneWidget);
    expect(find.byKey(const ValueKey('manuscriptLine:0')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点击当前播放行触发暂停恢复而不是跳转', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final manuscript = Manuscript.fromTimedJson([
      {'start': 0, 'end': 4000, 'text': '当前正在播放的这一行'},
      {'start': 4000, 'end': 8000, 'text': '下一行内容'},
    ])!;
    var toggles = 0, seeks = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TimedManuscriptReader(
            manuscript: manuscript,
            position: 1000,
            onSeek: (_) => seeks++,
            onTogglePlay: () => toggles++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('manuscriptActiveLine')),
        matching: find.byType(GestureDetector),
      ),
    );
    await tester.pump();
    expect(toggles, 1);
    expect(seeks, 0);
  });

  testWidgets('点击其他文稿行仍然跳转到该行', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final manuscript = Manuscript.fromTimedJson([
      {'start': 0, 'end': 4000, 'text': '第一行内容'},
      {'start': 4000, 'end': 8000, 'text': '第二行内容'},
    ])!;
    var toggles = 0;
    final seeks = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TimedManuscriptReader(
            manuscript: manuscript,
            position: 5000,
            onSeek: seeks.add,
            onTogglePlay: () => toggles++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('manuscriptLine:0')),
        matching: find.byType(GestureDetector),
      ),
    );
    await tester.pump();
    expect(toggles, 0);
    expect(seeks, [0]);
  });

  testWidgets('全屏文稿支持自定义字号并重新排版', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final manuscript = Manuscript.fromTimedJson([
      {'start': 0, 'end': 4000, 'text': '这一段文字会在字号变大后重新折行并保持当前朗读行居中显示'},
    ])!;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TimedManuscriptReader(
            manuscript: manuscript,
            position: 1000,
            onSeek: (_) {},
            fontSize: kMaxManuscriptFontSize,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('timedManuscriptScroll')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('字号在档位间变化后当前朗读行保持居中', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final segments = <Map<String, dynamic>>[];
    for (var i = 0; i < 30; i++) {
      segments.add({
        'start': i * 4000,
        'end': (i + 1) * 4000,
        'text': '这是第$i段测试文稿内容，用来验证字号变化之后当前朗读行是否仍然保持在屏幕中间，不被挤出显示区域。',
      });
    }
    final manuscript = Manuscript.fromTimedJson(segments)!;
    Widget build(double size) => MaterialApp(
      home: Scaffold(
        body: TimedManuscriptReader(
          manuscript: manuscript,
          position: 10 * 4000 + 2000,
          onSeek: (_) {},
          fontSize: size,
        ),
      ),
    );
    for (final size in [kDefaultManuscriptFontSize, 33.0, 76.0, 12.0]) {
      await tester.pumpWidget(build(size));
      await tester.pumpAndSettle();
      final active = find.byKey(const ValueKey('manuscriptActiveLine'));
      expect(active, findsOneWidget);
      expect(tester.getRect(active).center.dy, closeTo(400, 1));
      expect(tester.takeException(), isNull);
    }
  });

  test('字号档位以 21 为标准且向上跨度逐级放大', () {
    final levels = kManuscriptFontLevels;
    expect(kDefaultManuscriptFontSize, 21);
    expect(levels[manuscriptFontLevelIndex(21)].name, '标准');
    for (var i = 1; i < levels.length; i++) {
      expect(levels[i].size, greaterThan(levels[i - 1].size));
    }
    final gaps = <double>[
      for (var i = 1; i < levels.length; i++)
        levels[i].size - levels[i - 1].size,
    ];
    expect(gaps.last, greaterThan(gaps[gaps.length - 2]));
    expect(gaps[gaps.length - 2], greaterThan(gaps[gaps.length - 3]));
    expect(levels.last.size, 76);
    expect(manuscriptFontLevelIndex(50), levels.length - 3);
  });

  test('AI 文稿正文解码失败抛出协议错误', () {
    expect(
      () => XmlyCrypto.manuscriptText('not-hex'),
      throwsA(isA<XmlyException>()),
    );
  });
}
