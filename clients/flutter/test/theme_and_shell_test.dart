import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:state_of_me/bridge/mock_collector_bridge.dart';
import 'package:state_of_me/main.dart';
import 'package:state_of_me/services/update_checker.dart';
import 'package:state_of_me/theme/flclash_theme.dart';
import 'package:state_of_me/widgets/common_card.dart';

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
    testWidgets('width >= 720 renders NavigationRail without NavigationBar/FAB', (
      tester,
    ) async {
      final bridge = MockCollectorBridge(isDesktop: true);
      addTearDown(bridge.dispose);

      await tester.binding.setSurfaceSize(const Size(1024, 720));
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

      expect(find.byType(NavigationRail), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);

      // Navigate to Settings and switch to Pure Black
      await tester.tap(find.text('设置'));
      await tester.pumpAndSettle();
      expect(find.text('Pure Black'), findsOneWidget);
      await tester.tap(find.text('Pure Black'));
      await tester.pumpAndSettle();

      final theme = Theme.of(tester.element(find.byType(Scaffold).first));
      expect(theme.scaffoldBackgroundColor, const Color(0xFF000000));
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
