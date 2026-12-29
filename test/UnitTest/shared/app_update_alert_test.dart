import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/shared/widgets/app_update_alert.dart';
import 'package:mobo_manufacturing_app/shared/widgets/mobo/mobo_theme.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:upgrader/upgrader.dart';
import 'package:version/version.dart';

/// A store that answers with a fixed listing instead of scraping Play / Apple.
class _FakeStore extends UpgraderStore {
  _FakeStore(this.storeVersion);

  final String storeVersion;

  @override
  Future<UpgraderVersionInfo> getVersionInfo({
    required UpgraderState state,
    required Version installedVersion,
    required String? country,
    required String? language,
  }) async => UpgraderVersionInfo(
    appStoreListingURL:
        'https://play.google.com/store/apps/details?id=com.cybrosys.mobo_manufacturing_app',
    appStoreVersion: Version.parse(storeVersion),
    installedVersion: installedVersion,
    releaseNotes: 'Faster order list',
  );
}

Upgrader _upgrader({required String store, String? minAppVersion}) {
  UpgraderStore fake() => _FakeStore(store);
  return Upgrader(
    minAppVersion: minAppVersion,
    storeController: UpgraderStoreController(
      onAndroid: fake,
      oniOS: fake,
      onLinux: fake,
      onMacOS: fake,
      onWindows: fake,
    ),
  )..installPackageInfo(
    packageInfo: PackageInfo(
      appName: 'mobo Manufacturing',
      packageName: 'com.cybrosys.mobo_manufacturing_app',
      version: '1.0.1',
      buildNumber: '3',
    ),
  );
}

Future<void> _pump(WidgetTester tester, Upgrader upgrader) async {
  await tester.pumpWidget(
    MaterialApp(
      home: AppUpdateAlert(
        upgrader: upgrader,
        child: const Scaffold(body: Text('home')),
      ),
    ),
  );
  // The store lookup, then the dialog's Future.delayed(Duration.zero).
  await tester.pumpAndSettle();
  await tester.pump(const Duration(milliseconds: 10));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('no dialog when the store has the installed version', (
    tester,
  ) async {
    await _pump(tester, _upgrader(store: '1.0.1'));

    expect(find.text('Update Required'), findsNothing);
  });

  testWidgets('a newer store version shows Update Now and Maybe Later', (
    tester,
  ) async {
    await _pump(tester, _upgrader(store: '1.0.2'));

    expect(find.text('Update Required'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
    expect(find.text('Update Now'), findsOneWidget);
    expect(find.text('Maybe Later'), findsOneWidget);

    await tester.tap(find.text('Maybe Later'));
    await tester.pumpAndSettle();
    expect(find.text('Update Required'), findsNothing);
  });

  testWidgets('a build-number-only bump does not show the dialog', (
    tester,
  ) async {
    // The installed build is 1.0.1+3; the store's 1.0.1+9 is the same version.
    await _pump(tester, _upgrader(store: '1.0.1+9'));

    expect(find.text('Update Required'), findsNothing);
  });

  testWidgets('dark mode keeps the Mobo Update Now button', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: AppUpdateAlert(
          upgrader: _upgrader(store: '1.0.2'),
          child: const Scaffold(body: Text('home')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 10));
    await tester.pumpAndSettle();

    final button = tester.widget<ElevatedButton>(
      find.widgetWithText(ElevatedButton, 'Update Now'),
    );
    expect(button.style?.backgroundColor?.resolve({}), MoboTheme.primaryColor);
  });

  testWidgets('below the minimum version the dialog cannot be dismissed', (
    tester,
  ) async {
    await _pump(tester, _upgrader(store: '1.0.2', minAppVersion: '1.0.2'));

    expect(find.text('Update Required'), findsOneWidget);
    expect(find.text('Update Now'), findsOneWidget);
    expect(find.text('Maybe Later'), findsNothing);

    // Neither the back button nor a tap on the barrier closes it.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('Update Required'), findsOneWidget);
  });
}
