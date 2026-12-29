import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Every floating action button is the brand colour with a white icon, in both
/// themes — from the theme, never from a colour chosen on a screen.
void main() {
  // `AppTheme` loads Google Fonts, which cannot be fetched under test, so the
  // two themes are read as source: each must carry the style, and the style is
  // then drawn here to see what it gives.
  final source = File('lib/shared/utils/app_theme.dart').readAsStringSync();

  test('both themes set the floating action button style', () {
    final styles = RegExp(
      r'floatingActionButtonTheme:\s*const FloatingActionButtonThemeData\(\s*'
      r'backgroundColor: primaryColor,\s*foregroundColor: Colors\.white,\s*\)',
    ).allMatches(source);

    expect(
      styles,
      hasLength(2),
      reason: 'one in the light theme, one in the dark',
    );
  });

  for (final brightness in Brightness.values) {
    testWidgets('${brightness.name}: primary button, white icon', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            brightness: brightness,
            floatingActionButtonTheme: const FloatingActionButtonThemeData(
              backgroundColor: Color(0xFFC03355),
              foregroundColor: Colors.white,
            ),
          ),
          home: Scaffold(
            floatingActionButton: FloatingActionButton(
              onPressed: () {},
              child: const Icon(Icons.add),
            ),
          ),
        ),
      );

      final material = tester.widget<Material>(
        find
            .descendant(
              of: find.byType(FloatingActionButton),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(material.color, const Color(0xFFC03355));
      expect(
        IconTheme.of(tester.element(find.byIcon(Icons.add))).color,
        Colors.white,
      );
    });
  }

  test('no screen colours a floating action button itself', () {
    final offenders = <String>[];
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final code = file.readAsStringSync();
      for (final match in RegExp(r'FloatingActionButton\(').allMatches(code)) {
        // The arguments up to the button's `child:`/closing, roughly.
        final call = code.substring(match.start, match.start + 700);
        final own = call.split(RegExp(r'\bchild:'))[0];
        if (own.contains('backgroundColor') ||
            own.contains('foregroundColor')) {
          final line =
              '\n'.allMatches(code.substring(0, match.start)).length + 1;
          offenders.add('${file.path}:$line');
        }
      }
    }
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });

  test('no floating action button icon picks its own colour', () {
    final offenders = <String>[];
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final code = file.readAsStringSync();
      for (final match in RegExp(r'FloatingActionButton\(').allMatches(code)) {
        final call = code.substring(match.start, match.start + 1800);
        final icon = RegExp(r'Icon\(([^;]*?)\)\s*[,)]').firstMatch(
          call.substring(!call.contains('child:') ? 0 : call.indexOf('child:')),
        );
        if (icon != null && icon.group(1)!.contains('color:')) {
          final line =
              '\n'.allMatches(code.substring(0, match.start)).length + 1;
          offenders.add('${file.path}:$line');
        }
      }
    }
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });
}
