import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_manufacturing_app/Dashboard/widgets/profile_avatar.dart';
import 'package:mobo_manufacturing_app/globals.dart';
import 'package:mobo_manufacturing_app/shared/widgets/skeleton.dart';
import 'package:shimmer/shimmer.dart';

/// The profile icon in the top bar.
void main() {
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

  Widget host(Widget child, {Brightness brightness = Brightness.light}) =>
      MaterialApp(
        theme: ThemeData(brightness: brightness),
        home: Scaffold(body: Center(child: child)),
      );

  group('while the profile loads', () {
    testWidgets('it is a shimmering circle of the same size', (tester) async {
      await tester.pumpWidget(
        host(const ProfileAvatar(imageBytes: null, loading: true)),
      );

      expect(find.byType(Shimmer), findsOneWidget);
      expect(find.byType(SkeletonCircle), findsOneWidget);
      expect(find.byType(CircleAvatar), findsNothing);
      expect(tester.getSize(find.byType(SkeletonCircle)), const Size(40, 40));
    });

    testWidgets('in the colours every placeholder shares', (tester) async {
      await tester.pumpWidget(
        host(const ProfileAvatar(imageBytes: null, loading: true)),
      );
      var gradient =
          tester.widget<Shimmer>(find.byType(Shimmer)).gradient
              as LinearGradient;
      expect(gradient.colors.first, Colors.grey.shade300);
      expect(gradient.colors, contains(Colors.grey.shade100));

      await tester.pumpWidget(
        host(
          const ProfileAvatar(imageBytes: null, loading: true),
          brightness: Brightness.dark,
        ),
      );
      // The theme change animates.
      await tester.pump(const Duration(milliseconds: 400));
      gradient =
          tester.widget<Shimmer>(find.byType(Shimmer)).gradient
              as LinearGradient;
      expect(gradient.colors.first, Colors.grey.shade800);
    });

    testWidgets('takes the place of the picture without changing the bar', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(const ProfileAvatar(imageBytes: null, loading: true)),
      );
      final loading = tester.getSize(find.byType(SkeletonCircle));

      await tester.pumpWidget(
        host(const ProfileAvatar(imageBytes: null, loading: false)),
      );
      final loaded = tester.getSize(find.byType(CircleAvatar));

      expect(loaded, loading);
    });

    testWidgets('never covers a picture that is already there', (tester) async {
      await tester.pumpWidget(
        host(ProfileAvatar(imageBytes: png, loading: true)),
      );

      expect(find.byType(Shimmer), findsNothing);
      expect(find.byType(Image), findsOneWidget);
    });

    testWidgets('an empty picture counts as none', (tester) async {
      await tester.pumpWidget(
        host(ProfileAvatar(imageBytes: Uint8List(0), loading: true)),
      );

      expect(find.byType(Shimmer), findsOneWidget);
    });
  });

  group('once loaded', () {
    testWidgets('no picture: a person on the brand colour', (tester) async {
      await tester.pumpWidget(host(const ProfileAvatar(imageBytes: null)));

      expect(find.byType(Shimmer), findsNothing);
      expect(find.byIcon(HugeIcons.strokeRoundedUser), findsOneWidget);
      final avatar = tester.widget<CircleAvatar>(find.byType(CircleAvatar));
      expect(avatar.backgroundColor, AppStyle.primaryColor);
      expect(avatar.radius, 20);
    });

    testWidgets('a photo is drawn in the circle', (tester) async {
      await tester.pumpWidget(host(ProfileAvatar(imageBytes: png)));

      expect(find.byType(Image), findsOneWidget);
      expect(find.byType(ClipOval), findsOneWidget);
    });

    testWidgets('the SVG Odoo gives as the default avatar is drawn', (
      tester,
    ) async {
      await tester.pumpWidget(host(ProfileAvatar(imageBytes: svg)));

      expect(find.byType(SvgPicture), findsOneWidget);
      expect(find.byType(Image), findsNothing);
    });

    testWidgets('a picture that cannot be read does not break the bar', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(ProfileAvatar(imageBytes: Uint8List.fromList([1, 2, 3, 4]))),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(tester.takeException(), isNull);
    });
  });
}
