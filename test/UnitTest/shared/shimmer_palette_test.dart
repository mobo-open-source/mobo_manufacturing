import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/shared/widgets/skeleton.dart';
import 'package:shimmer/shimmer.dart';

/// Every placeholder in the app shimmers in the colours of the Scrap list.
void main() {
  Widget host(Widget child, {Brightness brightness = Brightness.light}) =>
      MaterialApp(
        theme: ThemeData(brightness: brightness),
        home: Scaffold(body: child),
      );

  LinearGradient gradientOf(WidgetTester tester) =>
      tester.widget<Shimmer>(find.byType(Shimmer).first).gradient
          as LinearGradient;

  group('the palette is the Scrap list\'s', () {
    testWidgets('light', (tester) async {
      late BuildContext context;
      await tester.pumpWidget(
        host(
          Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      );

      expect(ShimmerPalette.base(context), Colors.grey.shade300);
      expect(ShimmerPalette.highlight(context), Colors.grey.shade100);
    });

    testWidgets('dark', (tester) async {
      late BuildContext context;
      await tester.pumpWidget(
        host(
          Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
          brightness: Brightness.dark,
        ),
      );

      expect(ShimmerPalette.base(context), Colors.grey.shade800);
      expect(ShimmerPalette.highlight(context), Colors.grey.shade700);
    });
  });

  group('the shared skeletons use it', () {
    testWidgets('a block, in light', (tester) async {
      await tester.pumpWidget(host(const SkeletonCard(height: 40)));

      final gradient = gradientOf(tester);
      expect(gradient.colors.first, Colors.grey.shade300);
      expect(gradient.colors, contains(Colors.grey.shade100));
    });

    testWidgets('a block, in dark', (tester) async {
      await tester.pumpWidget(
        host(const SkeletonCard(height: 40), brightness: Brightness.dark),
      );

      final gradient = gradientOf(tester);
      expect(gradient.colors.first, Colors.grey.shade800);
      expect(gradient.colors, contains(Colors.grey.shade700));
    });

    testWidgets('a shape on its own — the same colours', (tester) async {
      await tester.pumpWidget(
        host(const SkeletonShimmer(child: SkeletonCircle(size: 40))),
      );

      final gradient = gradientOf(tester);
      expect(gradient.colors.first, Colors.grey.shade300);
      expect(gradient.colors, contains(Colors.grey.shade100));
    });

    testWidgets('lines on a card take the card\'s colour, so it stays solid', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(
          const SkeletonCard(
            height: 80,
            child: SkeletonBar(width: 50, height: 10),
          ),
        ),
      );

      // Two shimmers (the card and its lines), the same colours.
      final shimmers = tester
          .widgetList<Shimmer>(find.byType(Shimmer))
          .map((s) => (s.gradient as LinearGradient).colors)
          .toList();
      expect(shimmers, hasLength(2));
      expect(shimmers[0], shimmers[1]);
    });
  });

  test('no shimmer in the app picks colours of its own', () {
    final offenders = <String>[];
    final shimmer = RegExp(r'Shimmer\.fromColors\(');

    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final code = file.readAsStringSync();
      for (final match in shimmer.allMatches(code)) {
        final call = code.substring(match.start, match.start + 260);
        if (!call.contains('ShimmerPalette.base(') ||
            !call.contains('ShimmerPalette.highlight(')) {
          final line =
              '\n'.allMatches(code.substring(0, match.start)).length + 1;
          offenders.add('${file.path}:$line');
        }
      }
    }

    expect(
      offenders,
      isEmpty,
      reason:
          'Use ShimmerPalette.base/highlight (lib/shared/widgets/skeleton.dart) '
          'so every placeholder shimmers in the same colours:\n'
          '${offenders.join('\n')}',
    );
  });
}
