import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_manufacturing_app/DashboardHome/bloc/dashboard_state.dart';
import 'package:mobo_manufacturing_app/DashboardHome/model/dashboard_models.dart';
import 'package:mobo_manufacturing_app/DashboardHome/widgets/dashboard_cards.dart';
import 'package:mobo_manufacturing_app/DashboardHome/widgets/dashboard_work_centers.dart';
import 'package:mobo_manufacturing_app/DashboardHome/widgets/dashboard_greeting.dart';
import 'package:mobo_manufacturing_app/globals.dart';
import 'package:mobo_manufacturing_app/shared/widgets/mobo/mobo_theme.dart'
    show StatusColors;
import 'package:mobo_manufacturing_app/shared/widgets/skeleton.dart';
import 'package:shimmer/shimmer.dart';

import '../BoM/bom_harness.dart';

Widget _host(Widget child, {double width = 400}) => MaterialApp(
  // The default ink sparkle shader does not load under `flutter test`.
  theme: ThemeData(splashFactory: NoSplash.splashFactory),
  home: Scaffold(
    body: Center(
      child: SizedBox(
        width: width,
        child: SingleChildScrollView(child: child),
      ),
    ),
  ),
);
DateTime Function() _at(int hour) =>
    () => DateTime(2026, 10, 15, hour, 30);

/// The text the greeting card writes for [name] at [hour].
String _greetingAt(int hour, String? name) =>
    DashboardGreetingCard(userName: name, clock: _at(hour)).buildGreetingText();

void main() {
  group('the greeting words', () {
    test('follow the hour, as the Rental app\'s do', () {
      expect(_greetingAt(0, 'Ana'), 'Good Morning Ana!');
      expect(_greetingAt(9, 'Ana'), 'Good Morning Ana!');
      expect(_greetingAt(11, 'Ana'), 'Good Morning Ana!');
      expect(_greetingAt(12, 'Ana'), 'Good Afternoon Ana!');
      expect(_greetingAt(16, 'Ana'), 'Good Afternoon Ana!');
      expect(_greetingAt(17, 'Ana'), 'Good Evening Ana!');
      expect(_greetingAt(23, 'Ana'), 'Good Evening Ana!');
    });

    test('use the first name only', () {
      expect(_greetingAt(9, 'Ana Silva'), 'Good Morning Ana!');
      expect(_greetingAt(9, '  Ana   Silva  '), 'Good Morning Ana!');
      expect(_greetingAt(9, 'Ana'), 'Good Morning Ana!');
    });

    test('leave the name out when there is none', () {
      for (final name in [
        null,
        '',
        '   ',
        'User',
        'user',
        'Unknown',
        'false',
      ]) {
        expect(_greetingAt(9, name), 'Good Morning!', reason: '"$name"');
      }
      // A real name that merely starts like a placeholder is a name.
      expect(_greetingAt(9, 'Unknowna Smith'), 'Good Morning Unknowna!');
    });

    test('first name of a full name', () {
      expect(DashboardGreetingCard.firstNameOf('Shahad Kumar'), 'Shahad');
      expect(DashboardGreetingCard.firstNameOf(null), isNull);
      expect(DashboardGreetingCard.firstNameOf('Unknown'), isNull);
    });
  });

  group('the greeting card', () {
    Widget card({
      String? name = 'Ana Silva',
      Widget? avatar,
      bool loading = false,
      bool offline = false,
      int hour = 9,
      double width = 400,
    }) => _host(
      DashboardGreetingCard(
        userName: name,
        userAvatarWidget: avatar,
        isLoading: loading,
        isOffline: offline,
        clock: _at(hour),
      ),
      width: width,
    );

    testWidgets('greets by name, with the line under it', (tester) async {
      await tester.pumpWidget(card());

      expect(find.text('Good Morning Ana!'), findsOneWidget);
      expect(
        find.text('Manage Your Manufacturing Operations Efficiently'),
        findsOneWidget,
      );
    });

    testWidgets('is a card in the brand colour with the picture on the right', (
      tester,
    ) async {
      await tester.pumpWidget(card(avatar: const Text('PIC')));

      final theme = Theme.of(
        tester.element(find.byType(DashboardGreetingCard)),
      );
      final box = tester.widget<Container>(
        find
            .descendant(
              of: find.byType(DashboardGreetingCard),
              matching: find.byType(Container),
            )
            .first,
      );
      final decoration = box.decoration as BoxDecoration;
      expect(decoration.color, theme.primaryColor);
      expect(decoration.borderRadius, BorderRadius.circular(16));

      // 56 wide, at the right edge of the text.
      final picture = tester.getRect(find.text('PIC'));
      final words = tester.getRect(find.text('Good Morning Ana!'));
      expect(picture.left, greaterThan(words.left));
      // The ring is 56 across; the picture sits inside its 2-wide border.
      final ring = find
          .ancestor(of: find.byType(ClipOval), matching: find.byType(Container))
          .first;
      expect(tester.getSize(ring), const Size(56, 56));
      expect(tester.getSize(find.byType(ClipOval)), const Size(52, 52));
    });

    testWidgets('without a picture it shows a person', (tester) async {
      await tester.pumpWidget(card());

      expect(find.byIcon(Icons.person), findsOneWidget);
    });

    testWidgets('the words follow the hour on screen', (tester) async {
      await tester.pumpWidget(card(hour: 14));
      expect(find.text('Good Afternoon Ana!'), findsOneWidget);

      await tester.pumpWidget(card(hour: 20));
      expect(find.text('Good Evening Ana!'), findsOneWidget);
    });

    testWidgets('offline, says so under the greeting', (tester) async {
      await tester.pumpWidget(card(offline: true));

      expect(
        find.text('Working offline - some features may be limited'),
        findsOneWidget,
      );
      expect(
        find.text('Manage Your Manufacturing Operations Efficiently'),
        findsNothing,
      );
      final style = tester
          .widget<Text>(
            find.text('Working offline - some features may be limited'),
          )
          .style;
      expect(style?.color, Colors.orange[200]);
    });

    testWidgets('loading is one solid shimmering block, nothing drawn on it', (
      tester,
    ) async {
      await tester.pumpWidget(card(loading: true, avatar: const Text('PIC')));

      expect(find.byType(Shimmer), findsOneWidget);
      expect(find.byType(SkeletonCard), findsOneWidget);
      expect(find.byType(SkeletonBar), findsNothing);
      expect(find.byType(SkeletonCircle), findsNothing);
      expect(find.textContaining('Good'), findsNothing);
      expect(find.text('PIC'), findsNothing);

      // Grey like every other placeholder, not the brand colour.
      final gradient =
          tester.widget<Shimmer>(find.byType(Shimmer)).gradient
              as LinearGradient;
      expect(gradient.colors.first, Colors.grey.shade300);
      final theme = Theme.of(tester.element(find.byType(Shimmer)));
      expect(gradient.colors, isNot(contains(theme.primaryColor)));
    });

    testWidgets('does not change height when the details arrive', (
      tester,
    ) async {
      // Wide enough for the line under the greeting to stay on one line even
      // in the very wide test font, as it does on a phone.
      tester.view.physicalSize = const Size(2000, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(card(loading: true, width: 1400));
      final loading = tester.getSize(find.byType(DashboardGreetingCard)).height;

      await tester.pumpWidget(card(avatar: const Text('PIC'), width: 1400));
      final loaded = tester.getSize(find.byType(DashboardGreetingCard)).height;

      expect(loaded, closeTo(loading, 1));
    });

    testWidgets('a long name is cut, not overflowed', (tester) async {
      await tester.pumpWidget(
        card(
          name: 'Bartholomew-Maximilian-Alexander-Fitzgerald-Montgomery',
          width: 260,
        ),
      );

      expect(tester.takeException(), isNull);
    });
  });

  group('the avatar', () {
    // A 1×1 PNG.
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
    );
    final svg = Uint8List.fromList(
      utf8.encode(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10">'
        '<rect width="10" height="10"/></svg>',
      ),
    );

    testWidgets('no picture: a person on a soft background', (tester) async {
      await tester.pumpWidget(_host(const DashboardAvatar(imageBytes: null)));

      expect(find.byIcon(HugeIcons.strokeRoundedUser), findsOneWidget);
      expect(find.byType(Image), findsNothing);
    });

    testWidgets('empty bytes are no picture', (tester) async {
      await tester.pumpWidget(_host(DashboardAvatar(imageBytes: Uint8List(0))));

      expect(find.byIcon(HugeIcons.strokeRoundedUser), findsOneWidget);
    });

    testWidgets('a photo is drawn as an image', (tester) async {
      await tester.pumpWidget(_host(DashboardAvatar(imageBytes: png)));

      expect(find.byType(Image), findsOneWidget);
    });

    testWidgets('an SVG, which Odoo gives as the default avatar, is drawn', (
      tester,
    ) async {
      await tester.pumpWidget(_host(DashboardAvatar(imageBytes: svg)));

      expect(find.byType(SvgPicture), findsOneWidget);
      expect(find.byType(Image), findsNothing);
    });

    testWidgets('while the picture is on its way it shimmers, not a person', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(const DashboardAvatar(imageBytes: null, loading: true)),
      );

      expect(find.byType(Shimmer), findsOneWidget);
      // A person icon would say "no picture", which is not known yet.
      expect(find.byIcon(HugeIcons.strokeRoundedUser), findsNothing);
      final gradient =
          tester.widget<Shimmer>(find.byType(Shimmer)).gradient
              as LinearGradient;
      expect(gradient.colors.first, Colors.grey.shade300);
    });

    testWidgets('a picture that is there is never covered by it', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(DashboardAvatar(imageBytes: png, loading: true)),
      );

      expect(find.byType(Shimmer), findsNothing);
      expect(find.byType(Image), findsOneWidget);
    });

    testWidgets('in the greeting only the picture shimmers, inside its ring', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          DashboardGreetingCard(
            userName: 'Ana',
            clock: _at(9),
            userAvatarWidget: const DashboardAvatar(
              imageBytes: null,
              loading: true,
            ),
          ),
        ),
      );

      // The words are there; the picture, which is still coming, is the shimmer.
      expect(find.text('Good Morning Ana!'), findsOneWidget);
      expect(find.byType(Shimmer), findsOneWidget);
      expect(find.byIcon(HugeIcons.strokeRoundedUser), findsNothing);
      expect(find.byIcon(Icons.person), findsNothing);
      // It fills the circle the ring leaves for it.
      expect(tester.getSize(find.byType(ClipOval)), const Size(52, 52));
    });

    test('tells an SVG from a photo', () {
      expect(DashboardAvatar.isSvg(svg), isTrue);
      expect(DashboardAvatar.isSvg(png), isFalse);
    });

    testWidgets('a picture that cannot be read falls back to the person', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(DashboardAvatar(imageBytes: Uint8List.fromList([1, 2, 3, 4]))),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(tester.takeException(), isNull);
    });
  });

  group('counts are written for people', () {
    test('thousands are separated', () {
      expect(formatCount(0), '0');
      expect(formatCount(999), '999');
      expect(formatCount(1000), '1,000');
      expect(formatCount(12345), '12,345');
      expect(formatCount(1234567), '1,234,567');
      expect(formatCount(-4200), '-4,200');
    });
  });

  group('a stat card', () {
    var opened = 0;
    var retried = 0;

    Widget card(MetricValue value, {DashboardMetric? metric}) => _host(
      SizedBox(
        width: 170,
        child: DashboardStatCard(
          metric: metric ?? DashboardMetric.delayedOrders,
          value: value,
          onOpen: () => opened++,
          onRetry: () => retried++,
        ),
      ),
    );

    setUp(() {
      opened = 0;
      retried = 0;
    });

    testWidgets('shows its number, title and hint, and opens the list', (
      tester,
    ) async {
      await tester.pumpWidget(card(const MetricValue.loaded(12345)));

      expect(find.text('12,345'), findsOneWidget);
      expect(find.byIcon(HugeIcons.strokeRoundedWifiOff01), findsNothing);
      expect(find.text('Delayed Orders'), findsOneWidget);
      expect(find.textContaining('Past their deadline'), findsOneWidget);

      await tester.tap(find.byType(DashboardStatCard));
      expect(opened, 1);
      expect(retried, 0);
    });

    testWidgets('a zero is shown as a zero, in the colour of any number', (
      tester,
    ) async {
      await tester.pumpWidget(card(const MetricValue.loaded(0)));
      expect(find.text('0'), findsOneWidget);
      final zero = tester.widget<Text>(find.text('0')).style?.color;

      await tester.pumpWidget(card(const MetricValue.loaded(5)));
      final five = tester.widget<Text>(find.text('5')).style?.color;

      // Not greyed out because there is nothing to show.
      expect(zero, five);
      expect(zero, Colors.black87);
    });

    testWidgets('only the dash of a failed card is muted', (tester) async {
      await tester.pumpWidget(card(const MetricValue.failed('x')));

      final dash = tester.widget<Text>(find.text('–')).style?.color;
      expect(dash, isNot(Colors.black87));
    });

    testWidgets('loading is one solid block, with nothing drawn on it', (
      tester,
    ) async {
      await tester.pumpWidget(card(const MetricValue.loading()));

      expect(find.byType(SkeletonCard), findsOneWidget);
      // Not component-wise: no bars, circles or lines inside the block.
      expect(find.byType(SkeletonBar), findsNothing);
      expect(find.byType(SkeletonCircle), findsNothing);
      expect(find.text('Delayed Orders'), findsNothing);

      await tester.tap(find.byType(SkeletonCard));
      expect(opened + retried, 0);
    });

    testWidgets('failed, says so and a tap asks again', (tester) async {
      await tester.pumpWidget(card(const MetricValue.failed('No internet')));

      expect(find.text('–'), findsOneWidget);
      expect(find.text('Could not load. Tap to retry.'), findsOneWidget);

      await tester.tap(find.byType(DashboardStatCard));
      expect(retried, 1);
      expect(opened, 0);
    });

    testWidgets('an older number is kept and marked, and still opens', (
      tester,
    ) async {
      await tester.pumpWidget(
        card(const MetricValue.failed('No internet', previous: 4)),
      );

      expect(find.text('4'), findsOneWidget);
      expect(find.text('–'), findsNothing);
      // The marker that it may be out of date.
      expect(find.byIcon(HugeIcons.strokeRoundedWifiOff01), findsOneWidget);

      await tester.tap(find.byType(DashboardStatCard));
      expect(opened, 1);
    });

    testWidgets('asking again is the solid block, even over a known number', (
      tester,
    ) async {
      await tester.pumpWidget(card(const MetricValue(value: 4, loading: true)));

      expect(find.byType(SkeletonCard), findsOneWidget);
      expect(find.byType(SkeletonBar), findsNothing);
      expect(find.text('4'), findsNothing);

      // It cannot be opened while it is being asked.
      await tester.tap(find.byType(SkeletonCard));
      expect(opened + retried, 0);
    });

    testWidgets('is described to a screen reader', (tester) async {
      final handle = tester.ensureSemantics();

      await tester.pumpWidget(card(const MetricValue.loaded(12)));
      expect(
        tester.getSemantics(find.byType(DashboardStatCard)).label,
        contains('Delayed Orders: 12'),
      );

      await tester.pumpWidget(card(const MetricValue.failed('x', previous: 3)));
      expect(
        tester.getSemantics(find.byType(DashboardStatCard)).label,
        contains('May be out of date'),
      );

      await tester.pumpWidget(card(const MetricValue.failed('x')));
      expect(
        tester.getSemantics(find.byType(DashboardStatCard)).label,
        contains('retry'),
      );
      handle.dispose();
    });

    testWidgets('survives large text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await tester.pumpWidget(
        card(
          const MetricValue.loaded(123456),
          metric: DashboardMetric.delayedOrders,
        ),
      );

      expect(tester.takeException(), isNull);
    });
  });

  group('rows of cards', () {
    DashboardState allLoaded(int count) => DashboardState(
      started: true,
      metrics: {
        for (final metric in DashboardMetric.values)
          metric: MetricValue.loaded(count),
      },
    );

    testWidgets('are two to a row, and a row is as tall as its tallest', (
      tester,
    ) async {
      usePhoneScreen(tester);
      await tester.pumpWidget(
        _host(
          DashboardCardRows(
            metrics: DashboardMetric.of(DashboardSection.manufacturingOrders),
            state: allLoaded(3),
            onOpen: (_) {},
            onRetry: (_) {},
          ),
          width: 360,
        ),
      );

      final cards = find.byType(DashboardStatCard);
      expect(cards, findsNWidgets(6));

      for (var row = 0; row < 3; row++) {
        final left = tester.getRect(cards.at(row * 2));
        final right = tester.getRect(cards.at(row * 2 + 1));
        expect(left.top, right.top);
        expect(left.height, right.height);
        expect(left.width, closeTo(right.width, 0.1));
      }
    });

    testWidgets('an odd card out keeps the width of the others', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          DashboardCardRows(
            metrics: const [
              DashboardMetric.openOrders,
              DashboardMetric.delayedOrders,
              DashboardMetric.draftOrders,
            ],
            state: allLoaded(1),
            onOpen: (_) {},
            onRetry: (_) {},
          ),
          width: 360,
        ),
      );

      final cards = find.byType(DashboardStatCard);
      expect(
        tester.getSize(cards.at(2)).width,
        closeTo(tester.getSize(cards.at(0)).width, 0.1),
      );
    });

    testWidgets('report which card was opened or retried', (tester) async {
      final opened = <DashboardMetric>[];
      final retried = <DashboardMetric>[];
      final state = allLoaded(5).withMetric(
        DashboardMetric.delayedOrders,
        const MetricValue.failed('x'),
      );

      await tester.pumpWidget(
        _host(
          DashboardCardRows(
            metrics: DashboardMetric.of(DashboardSection.manufacturingOrders),
            state: state,
            onOpen: opened.add,
            onRetry: retried.add,
          ),
          width: 360,
        ),
      );

      await tester.tap(find.text('Open Orders'));
      await tester.tap(find.text('Delayed Orders'));

      expect(opened, [DashboardMetric.openOrders]);
      expect(retried, [DashboardMetric.delayedOrders]);
    });
  });

  group('a work center card', () {
    const busy = WorkCenterOverview(
      id: 4,
      name: 'Assembly Line',
      state: WorkCenterState.running,
      total: 9,
      ready: 4,
      inProgress: 2,
      late: 1,
      oee: 87.6,
      oeeTarget: 90,
    );
    const quiet = WorkCenterOverview(id: 5, name: 'Packing');

    Widget card(
      WorkCenterOverview center, {
      List<DashboardLink>? opened,
      double width = 400,
    }) => _host(
      WorkCenterCard(center: center, onOpen: (link) => opened?.add(link)),
      width: width,
    );

    testWidgets('shows the name, the button, the counts and the OEE', (
      tester,
    ) async {
      await tester.pumpWidget(card(busy));

      expect(find.text('Assembly Line'), findsOneWidget);
      expect(find.text('Work Orders'), findsOneWidget);
      expect(find.text('To Launch'), findsOneWidget);
      expect(find.text('4'), findsOneWidget);
      expect(find.text('In Progress'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      expect(find.text('Late'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
      expect(find.text('OEE'), findsOneWidget);
      expect(find.text('88%'), findsOneWidget);
    });

    testWidgets('a count that is zero is not listed, as in Odoo', (
      tester,
    ) async {
      await tester.pumpWidget(
        card(
          const WorkCenterOverview(id: 1, name: 'Bench', total: 3, ready: 3),
        ),
      );

      expect(find.text('To Launch'), findsOneWidget);
      expect(find.text('In Progress'), findsNothing);
      expect(find.text('Late'), findsNothing);
      expect(find.text('OEE'), findsNothing);
    });

    testWidgets('the OEE is a Mobo bar filled to it', (tester) async {
      await tester.pumpWidget(card(busy));

      final bar = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(bar.value, closeTo(0.876, 0.001));
      expect(bar.color, AppStyle.primaryColor);
    });

    testWidgets('the button runs the full width under the numbers', (
      tester,
    ) async {
      await tester.pumpWidget(card(busy));

      final button = tester.getRect(find.byType(FilledButton));
      final cardRect = tester.getRect(find.byType(WorkCenterCard));
      expect(button.height, 48);
      // The card's 0.5px border takes a pixel of the 16px padding's room.
      expect(button.width, closeTo(cardRect.width - 32, 1));
      expect(
        button.top,
        greaterThan(tester.getRect(find.text('To Launch')).bottom),
      );
    });

    testWidgets('has no status dot beside the name', (tester) async {
      await tester.pumpWidget(card(busy));

      expect(find.byType(WorkCenterStatusDot), findsNothing);
      expect(find.text('Assembly Line'), findsOneWidget);
    });

    testWidgets('with no work it offers to plan orders', (tester) async {
      await tester.pumpWidget(card(quiet));

      expect(find.text('Plan Orders'), findsOneWidget);
      expect(find.text('Work Orders'), findsNothing);
      expect(find.text('To Launch'), findsNothing);
    });

    testWidgets('with work, the main button stays the filled primary one', (
      tester,
    ) async {
      await tester.pumpWidget(card(busy));

      expect(find.byType(OutlinedButton), findsNothing);
      final button = tester.widget<FilledButton>(find.byType(FilledButton));
      expect(button.style?.backgroundColor?.resolve({}), AppStyle.primaryColor);
      expect(button.style?.foregroundColor?.resolve({}), Colors.white);
    });

    testWidgets(
      'with no work, the button is outlined in the primary colour, not amber',
      (tester) async {
        await tester.pumpWidget(card(quiet));

        expect(find.byType(FilledButton), findsNothing);
        final button = tester.widget<OutlinedButton>(
          find.byType(OutlinedButton),
        );
        expect(
          button.style?.foregroundColor?.resolve({}),
          AppStyle.primaryColor,
        );
        expect(button.style?.side?.resolve({})?.color, AppStyle.primaryColor);
        expect(button.style?.backgroundColor, isNull);
      },
    );

    testWidgets('in the dark theme the button stays Mobo, as in light', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark().copyWith(
            splashFactory: NoSplash.splashFactory,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: WorkCenterCard(center: quiet, onOpen: (_) {}),
            ),
          ),
        ),
      );

      final button = tester.widget<OutlinedButton>(find.byType(OutlinedButton));
      expect(button.style?.foregroundColor?.resolve({}), AppStyle.primaryColor);
    });

    testWidgets('the OEE is red below its target and green at or above', (
      tester,
    ) async {
      await tester.pumpWidget(card(busy));
      expect(
        tester.widget<Text>(find.text('88%')).style?.color,
        StatusColors.red,
      );

      await tester.pumpWidget(
        card(
          const WorkCenterOverview(
            id: 4,
            name: 'Assembly Line',
            oee: 95,
            oeeTarget: 90,
          ),
        ),
      );
      expect(find.text('95%'), findsOneWidget);
      expect(
        tester.widget<Text>(find.text('95%')).style?.color,
        StatusColors.green,
      );
    });

    testWidgets('the main button opens what is ready or running there', (
      tester,
    ) async {
      final opened = <DashboardLink>[];
      await tester.pumpWidget(card(busy, opened: opened));

      await tester.tap(find.text('Work Orders'));

      expect(opened, [
        const DashboardLink(
          DashboardTab.workOrders,
          filters: ['ready', 'progress'],
          workCenterId: 4,
        ),
      ]);
    });

    testWidgets('each count opens its own work orders of that center', (
      tester,
    ) async {
      final opened = <DashboardLink>[];
      await tester.pumpWidget(card(busy, opened: opened));

      await tester.tap(find.text('To Launch'));
      await tester.tap(find.text('In Progress'));
      await tester.tap(find.text('Late'));

      expect(
        [for (final link in opened) link.filters],
        [
          ['ready'],
          ['progress'],
          ['late'],
        ],
      );
      for (final link in opened) {
        expect(link.tab, DashboardTab.workOrders);
        expect(link.workCenterId, 4);
      }
    });

    testWidgets('plan orders opens the work orders of that work center', (
      tester,
    ) async {
      final opened = <DashboardLink>[];
      await tester.pumpWidget(card(quiet, opened: opened));

      await tester.tap(find.text('Plan Orders'));

      expect(opened.single.tab, DashboardTab.workOrders);
      expect(opened.single.workCenterId, quiet.id);
      expect(opened.single.filters, WorkCenterLinks.toPlan);
    });

    testWidgets('holds on a narrow card with large text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await tester.pumpWidget(
        card(
          const WorkCenterOverview(
            id: 1,
            name: 'A very long work center name that has to wrap somewhere',
            total: 120,
            ready: 100,
            inProgress: 10,
            late: 10,
            oee: 100,
          ),
          width: 300,
        ),
      );

      expect(tester.takeException(), isNull);
    });
  });

  group('the status light', () {
    testWidgets('is grey, green or red as in Odoo', (tester) async {
      for (final (state, color) in [
        (WorkCenterState.idle, Colors.grey),
        (WorkCenterState.running, Colors.green),
        (WorkCenterState.blocked, Colors.red),
      ]) {
        await tester.pumpWidget(_host(WorkCenterStatusDot(state: state)));

        final dot = tester.widget<Container>(
          find.descendant(
            of: find.byType(WorkCenterStatusDot),
            matching: find.byType(Container),
          ),
        );
        expect((dot.decoration as BoxDecoration).color, color);
      }
    });

    testWidgets('says what it means to a screen reader', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        _host(const WorkCenterStatusDot(state: WorkCenterState.blocked)),
      );

      expect(find.bySemanticsLabel('Blocked'), findsOneWidget);
      handle.dispose();
    });
  });

  group('the weekly load graph', () {
    const graph = WorkCenterLoadGraph(
      labels: ['1 - 7 Oct', 'This Week', '15 - 21 Oct'],
      load: [8, 20, 12],
      excess: [0, 4.5, 0],
      limit: 40,
    );

    testWidgets('is drawn under the card, with a label for each week', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          WorkCenterCard(
            center: const WorkCenterOverview(
              id: 1,
              name: 'Bench',
              total: 1,
              graph: graph,
            ),
            onOpen: (_) {},
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(WorkCenterLoadChart), findsOneWidget);
      for (final label in graph.labels) {
        expect(find.text(label), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('the current week is bold, the others are not', (tester) async {
      await tester.pumpWidget(_host(const WorkCenterLoadChart(graph: graph)));
      await tester.pump(const Duration(milliseconds: 400));

      final current = tester.widget<Text>(find.text('This Week'));
      final other = tester.widget<Text>(find.text('1 - 7 Oct'));
      expect(current.style?.fontWeight, FontWeight.w600);
      expect(other.style?.fontWeight, isNull);
    });

    testWidgets('a card with no graph has none', (tester) async {
      await tester.pumpWidget(
        _host(
          WorkCenterCard(
            center: const WorkCenterOverview(id: 1, name: 'Bench'),
            onOpen: (_) {},
          ),
        ),
      );

      expect(find.byType(WorkCenterLoadChart), findsNothing);
    });

    testWidgets('survives a work center with no capacity and no load', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          const WorkCenterLoadChart(
            graph: WorkCenterLoadGraph(
              labels: ['A', 'B'],
              load: [0, 0],
              excess: [0, 0],
              limit: 0,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
    });
  });

  group('the work centers section', () {
    const bench = WorkCenterOverview(id: 1, name: 'Bench', total: 2, ready: 2);
    const paint = WorkCenterOverview(id: 2, name: 'Paint');

    Widget section(
      WorkCenterBoard board, {
      List<DashboardLink>? opened,
      VoidCallback? onRetry,
    }) => _host(
      DashboardWorkCenters(
        board: board,
        onOpen: (link) => opened?.add(link),
        onRetry: onRetry ?? () {},
      ),
    );

    testWidgets('is a card for each work center, in order', (tester) async {
      await tester.pumpWidget(
        section(const WorkCenterBoard(centers: [bench, paint])),
      );

      expect(find.byType(WorkCenterCard), findsNWidgets(2));
      expect(
        tester.getTopLeft(find.text('Bench')).dy,
        lessThan(tester.getTopLeft(find.text('Paint')).dy),
      );
    });

    testWidgets('none is said, not left blank', (tester) async {
      await tester.pumpWidget(section(const WorkCenterBoard(centers: [])));

      expect(find.text('No work centers'), findsOneWidget);
    });

    testWidgets('loading is solid blocks, with nothing drawn on them', (
      tester,
    ) async {
      await tester.pumpWidget(section(const WorkCenterBoard.loading()));

      expect(find.byType(SkeletonCard), findsNWidgets(2));
      expect(find.byType(SkeletonBar), findsNothing);
      expect(find.byType(WorkCenterCard), findsNothing);
    });

    testWidgets('asking again is a block for each card it has, to three', (
      tester,
    ) async {
      await tester.pumpWidget(
        section(const WorkCenterBoard(centers: [bench], loading: true)),
      );
      expect(find.byType(SkeletonCard), findsOneWidget);
      expect(find.text('Bench'), findsNothing);

      await tester.pumpWidget(
        section(
          const WorkCenterBoard(
            centers: [bench, paint, bench, paint, bench],
            loading: true,
          ),
        ),
      );
      expect(find.byType(SkeletonCard), findsNWidgets(3));
    });

    testWidgets('failed, says so and can be asked again', (tester) async {
      var retried = 0;
      await tester.pumpWidget(
        section(
          const WorkCenterBoard(error: 'No internet'),
          onRetry: () => retried++,
        ),
      );

      expect(
        find.text('The work centers could not be loaded.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Retry'));
      expect(retried, 1);
    });

    testWidgets('keeps the old cards when a refresh failed', (tester) async {
      await tester.pumpWidget(
        section(const WorkCenterBoard(centers: [bench], error: 'No internet')),
      );

      expect(find.text('Bench'), findsOneWidget);
      expect(find.text('Could not refresh the work centers.'), findsOneWidget);
    });

    testWidgets('reports where a tap leads', (tester) async {
      final opened = <DashboardLink>[];
      await tester.pumpWidget(
        section(const WorkCenterBoard(centers: [bench]), opened: opened),
      );

      await tester.tap(find.text('To Launch'));

      expect(opened.single.workCenterId, 1);
      expect(opened.single.filters, ['ready']);
    });
  });
}
