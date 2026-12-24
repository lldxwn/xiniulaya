import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xmly_flutter/common/widgets/app_glass_dock.dart';

void main() {
  testWidgets('底部导航支持按住横向拖动切换分类', (tester) async {
    var leading = 0, trailing = 0, player = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          bottomNavigationBar: AppGlassDock(
            leading: AppDockDestination(
              label: '发现',
              icon: 'i-explore',
              selected: true,
              onTap: () => leading++,
            ),
            trailing: AppDockDestination(
              label: '书架',
              icon: 'i-shelf',
              selected: false,
              onTap: () => trailing++,
            ),
            onPlayer: () => player++,
            playerKey: GlobalKey(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final leadingFinder = find.text('发现');
    final trailingFinder = find.text('书架');
    final from = tester.getCenter(leadingFinder);
    final to = tester.getCenter(trailingFinder);

    final gesture = await tester.startGesture(from);
    await gesture.moveBy(const Offset(40, 0));
    await tester.pump();
    await gesture.moveTo(Offset(to.dx, from.dy));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(trailing, 1);
    expect(leading, 0);
    expect(player, 0);

    await tester.tap(find.text('发现'));
    await tester.pumpAndSettle();
    expect(leading, 1);
    expect(player, 0);
  });

  testWidgets('底部导航贴近屏幕底部而非垂直居中', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          bottomNavigationBar: AppGlassDock(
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
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final dock = find.byType(AppGlassDock);
    final center = tester.getCenter(dock);
    final screenHeight = tester.getSize(find.byType(Scaffold)).height;
    expect(center.dy, greaterThan(screenHeight * 0.8));
    expect(tester.getSize(dock).height, lessThan(140));
  });
}
