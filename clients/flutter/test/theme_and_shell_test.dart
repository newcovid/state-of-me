import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:state_of_me/bridge/mock_collector_bridge.dart';
import 'package:state_of_me/main.dart';
import 'package:state_of_me/services/update_checker.dart';
import 'package:state_of_me/theme/flclash_theme.dart';
import 'package:state_of_me/widgets/common_card.dart';
import 'package:state_of_me/widgets/flclash_sidebar.dart';

void main() {
  group('FlClash Theme', () {
    test('supports light, dark, and pureBlack #000000 modes and 4 seeds', () {
      final lightTheme = FlClashTheme.build(
        mode: ThemeModeOption.light,
        preset: SeedPreset.indigoSlate,
      );
      expect(lightTheme.brightness, Brightness.light);
      expect(lightTheme.scaffoldBackgroundColor, const Color(0xFFF6F8FB));

      final darkTheme = FlClashTheme.build(
        mode: ThemeModeOption.dark,
        preset: SeedPreset.tealMint,
      );
      expect(darkTheme.brightness, Brightness.dark);
      expect(darkTheme.scaffoldBackgroundColor, const Color(0xFF0F141B));

      final blackTheme = FlClashTheme.build(
        mode: ThemeModeOption.pureBlack,
        preset: SeedPreset.violetBloom,
      );
      expect(blackTheme.brightness, Brightness.dark);
      expect(blackTheme.scaffoldBackgroundColor, const Color(0xFF000000));
      expect(blackTheme.cardColor, const Color(0xFF0A0A0C));
      final ext = blackTheme.extension<FlClashColors>()!;
      expect(ext.isPureBlack, isTrue);
      expect(ext.cardSurfaceElevated, const Color(0xFF141418));
      expect(ext.border, const Color.fromRGBO(255, 255, 255, 0.12));

      for (final preset in SeedPreset.values) {
        final themed = FlClashTheme.build(
          mode: ThemeModeOption.dark,
          preset: preset,
        );
        expect(themed.colorScheme.primary, isNotNull);
      }
    });

    testWidgets('CommonCard applies continuous rounded border', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: FlClashTheme.build(
            mode: ThemeModeOption.pureBlack,
            preset: SeedPreset.amberWarm,
          ),
          home: const Scaffold(
            body: CommonCard(
              isHero: true,
              child: Text('Hero Card'),
            ),
          ),
        ),
      );
      expect(find.text('Hero Card'), findsOneWidget);
      final material = tester.widget<Material>(
        find.ancestor(
          of: find.text('Hero Card'),
          matching: find.byType(Material),
        ).first,
      );
      expect(material.color, const Color(0xFF0A0A0C));
    });
  });

  group('AdaptiveShell Breakpoints', () {
    testWidgets('width >= 720 renders FlClashSidebar without NavigationBar/FAB', (
      tester,
    ) async {
      final bridge = MockCollectorBridge(isDesktop: true);
      addTearDown(bridge.dispose);

      await tester.binding.setSurfaceSize(const Size(1180, 760));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final updateChecker = UpdateChecker(
        client: MockClient((_) async => http.Response('{}', 200)),
      );
      addTearDown(updateChecker.close);

      await tester.pumpWidget(
        StateOfMeApp(
          bridge: bridge,
          enableDesktopLifecycle: false,
          updateChecker: updateChecker,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(FlClashSidebar), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);

      // Compact FlClash sidebar by default (64px) and pinned icon x-position
      final compactSize = tester.getSize(find.byType(FlClashSidebar));
      expect(compactSize.width, closeTo(FlClashSidebar.compactWidth, 0.5));
      final iconLeftBefore =
          tester.getTopLeft(find.byIcon(Icons.dashboard_rounded)).dx;

      // Smoothly expands to 184px while keeping icon pinned at exact same X
      await tester.tap(find.byTooltip('展开导航栏'));
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(FlClashSidebar)).width,
        closeTo(FlClashSidebar.expandedWidth, 0.5),
      );
      final iconLeftAfter =
          tester.getTopLeft(find.byIcon(Icons.dashboard_rounded)).dx;
      expect(iconLeftAfter, closeTo(iconLeftBefore, 0.1));

      // Collapses back to 64px cleanly
      await tester.tap(find.byTooltip('收起导航栏'));
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(FlClashSidebar)).width,
        closeTo(FlClashSidebar.compactWidth, 0.5),
      );

      // Visit every desktop tab to ensure elastic indicator & BentoRow grids work
      for (final idx in const [1, 2, 3]) {
        await tester.tap(find.byKey(ValueKey('sidebar_dest_$idx')));
        await tester.pumpAndSettle();
        expect(find.byType(BentoRow), findsWidgets);
      }

      // Switch to Pure Black in Settings
      expect(find.text('Pure Black'), findsOneWidget);
      await tester.tap(find.text('Pure Black'));
      await tester.pumpAndSettle();

      final theme = Theme.of(tester.element(find.byType(Scaffold).first));
      expect(theme.scaffoldBackgroundColor, const Color(0xFF000000));
    });

    testWidgets('narrow desktop (720..959) expands sidebar as overlay drawer', (
      tester,
    ) async {
      final bridge = MockCollectorBridge(isDesktop: true);
      addTearDown(bridge.dispose);
      final updateChecker = UpdateChecker(
        client: MockClient((_) async => http.Response('{}', 200)),
      );
      addTearDown(updateChecker.close);

      await tester.binding.setSurfaceSize(const Size(820, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        StateOfMeApp(
          bridge: bridge,
          enableDesktopLifecycle: false,
          updateChecker: updateChecker,
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tester.getSize(find.byType(FlClashSidebar)).width,
        closeTo(FlClashSidebar.compactWidth, 0.5),
      );
      await tester.tap(find.byTooltip('展开导航栏'));
      await tester.pumpAndSettle();
      // Inline sidebar stays compact while overlay drawer opens above content
      expect(
        tester.getSize(find.byType(FlClashSidebar)).width,
        closeTo(FlClashSidebar.compactWidth, 0.5),
      );
      expect(find.byTooltip('收起导航栏'), findsOneWidget);
      await tester.tap(find.byTooltip('收起导航栏'));
      await tester.pumpAndSettle();
    });

    testWidgets('width < 720 renders NavigationBar, SliverAppBar, and Sync FAB', (
      tester,
    ) async {
      final bridge = MockCollectorBridge(isDesktop: false);
      addTearDown(bridge.dispose);
      final updateChecker = UpdateChecker(
        client: MockClient((_) async => http.Response('{}', 200)),
      );
      addTearDown(updateChecker.close);

      await tester.binding.setSurfaceSize(const Size(412, 892));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        StateOfMeApp(
          bridge: bridge,
          enableDesktopLifecycle: false,
          updateChecker: updateChecker,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byType(SliverAppBar), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsOneWidget);
      expect(find.byType(NavigationRail), findsNothing);

      // Navigate to Collection page and verify filter mode chips (apps + players)
      await tester.tap(find.text('采集'));
      await tester.pumpAndSettle();
      expect(find.text('黑名单'), findsNWidgets(2));
    });
  });
}
