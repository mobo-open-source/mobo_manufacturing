import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/BoM/widgets/bom_shimmer.dart';
import 'package:mobo_manufacturing_app/shared/widgets/skeleton.dart';

/// The loading placeholders are solid blocks, and they fill the screen however
/// tall it is.
void main() {
  /// [child] in a space [height] tall, on a screen big enough to hold it.
  Widget host(Widget child, double height, WidgetTester tester) {
    tester.view.physicalSize = Size(400, height + 200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    return MaterialApp(
      home: Scaffold(
        body: Column(
          children: [SizedBox(height: height, child: child)],
        ),
      ),
    );
  }

  group('how many blocks cover a height', () {
    test('as many as it takes, the last one allowed to run past the edge', () {
      const step = BomListShimmer.cardHeight + 2 * BomListShimmer.cardMargin;

      expect(BomListShimmer.blocksFor(0), 1);
      expect(BomListShimmer.blocksFor(step), 1);
      expect(BomListShimmer.blocksFor(step + 1), 2);
      expect(BomListShimmer.blocksFor(step * 5), 5);
      expect(BomListShimmer.blocksFor(step * 5 - 1), 5);
    });

    test('a height that cannot be measured gets the fallback count', () {
      expect(BomListShimmer.blocksFor(double.infinity), 6);
      expect(BomListShimmer.blocksFor(double.infinity, fallback: 3), 3);
    });

    test('the form always has its header and two sections', () {
      expect(BomFormShimmer.blockHeightsFor(0), [132, 176, 176]);
      expect(BomFormShimmer.blockHeightsFor(double.infinity), [132, 176, 176]);
    });
  });

  group('the list placeholder', () {
    for (final height in [300.0, 733.0, 1400.0, 2200.0]) {
      testWidgets('fills a ${height.round()}-tall screen', (tester) async {
        await tester.pumpWidget(host(const BomListShimmer(), height, tester));

        final blocks = find.byType(SkeletonCard);
        final count = tester.widgetList(blocks).length;
        const step = BomListShimmer.cardHeight + 2 * BomListShimmer.cardMargin;

        // The last block reaches the bottom edge, and nothing beyond that is
        // built for no reason.
        expect(count * step, greaterThanOrEqualTo(height));
        expect((count - 1) * step, lessThan(height));
        expect(
          tester.getRect(blocks.last).bottom + BomListShimmer.cardMargin,
          greaterThanOrEqualTo(height),
        );
      });
    }

    testWidgets('is solid blocks with nothing drawn on them', (tester) async {
      await tester.pumpWidget(host(const BomListShimmer(), 900, tester));

      expect(find.byType(SkeletonCard), findsWidgets);
      expect(find.byType(SkeletonBar), findsNothing);
      expect(find.byType(SkeletonCircle), findsNothing);
    });

    testWidgets('does not scroll or overflow', (tester) async {
      await tester.pumpWidget(host(const BomListShimmer(), 500, tester));

      expect(tester.takeException(), isNull);
      final scroll = tester.widget<SingleChildScrollView>(
        find.byType(SingleChildScrollView),
      );
      expect(scroll.physics, isA<NeverScrollableScrollPhysics>());
    });
  });

  group('the form placeholder', () {
    for (final height in [400.0, 733.0, 1400.0, 2200.0]) {
      testWidgets('fills a ${height.round()}-tall screen', (tester) async {
        await tester.pumpWidget(host(const BomFormShimmer(), height, tester));

        final blocks = find.byType(SkeletonCard);
        expect(tester.widgetList(blocks).length, greaterThanOrEqualTo(3));
        expect(
          tester.getRect(blocks.last).bottom,
          greaterThanOrEqualTo(height),
          reason: 'the last block must reach the bottom edge',
        );
        // The header is first and is its own, shorter block.
        expect(
          tester.getSize(blocks.first).height,
          BomFormShimmer.headerHeight,
        );
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('is solid blocks with nothing drawn on them', (tester) async {
      await tester.pumpWidget(host(const BomFormShimmer(), 900, tester));

      expect(find.byType(SkeletonBar), findsNothing);
      expect(find.byType(SkeletonCircle), findsNothing);
    });
  });
}
