import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The Bill of Materials and Dashboard code never asserts a value is non-null with `!`, and
/// never casts what Odoo sent with `as`.
///
/// Both turn an unexpected answer into a crash — the first load of the list
/// once failed with "Null check operator used on a null value" because of a
/// `previous!` that a nullable comparison let through — so instead every
/// optional value is checked where it is used and every answer is read through
/// a helper that skips what it cannot read.
void main() {
  final sources = [
    for (final file in Directory('lib/BoM').listSync(recursive: true))
      if (file is File && file.path.endsWith('.dart')) file,
    // The dashboard reads the same answers and holds to the same rule.
    for (final file in Directory('lib/DashboardHome').listSync(recursive: true))
      if (file is File && file.path.endsWith('.dart')) file,
    // So does the work center module, which is built the same way.
    for (final file in Directory('lib/WorkCenters').listSync(recursive: true))
      if (file is File && file.path.endsWith('.dart')) file,
    File('lib/shared/services/group_service.dart'),
    File('lib/shared/widgets/connectivity_banner.dart'),
  ];

  /// The code of [file] without comments and string literals, which may
  /// legitimately contain `!` and the word `as`.
  String codeOf(File file) {
    var code = file.readAsStringSync();
    code = code.replaceAll(RegExp(r'/\*[\s\S]*?\*/'), '');
    code = code.replaceAll(RegExp(r'//.*'), '');
    code = code.replaceAll(RegExp(r"'''[\s\S]*?'''"), "''");
    code = code.replaceAll(RegExp(r"'(?:\\.|[^'\\\n])*'"), "''");
    code = code.replaceAll(RegExp(r'"(?:\\.|[^"\\\n])*"'), '""');
    return code;
  }

  test('there are sources to check', () {
    expect(sources.length, greaterThan(10));
  });

  test('no null-check operator', () {
    // `x!`, `x!.y`, `x![i]`, `f()!` — but not `!=` and not the type test `is!`.
    final bang = RegExp(r'(?<!\bis)(?<=[\w\)\]])!(?![=])');
    final offenders = <String>[];

    for (final file in sources) {
      final lines = codeOf(file).split('\n');
      for (var i = 0; i < lines.length; i++) {
        if (bang.hasMatch(lines[i])) {
          offenders.add('${file.path}:${i + 1}  ${lines[i].trim()}');
        }
      }
    }

    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });

  test('no unchecked cast of a response', () {
    final cast = RegExp(
      r'\bas\s+(?:int|double|num|String|bool|Map|List|T|Object)\b\??',
    );
    final offenders = <String>[];

    for (final file in sources) {
      final lines = codeOf(file).split('\n');
      for (var i = 0; i < lines.length; i++) {
        // `import 'x' as y` is a prefix, not a cast.
        if (lines[i].trimLeft().startsWith('import')) continue;
        if (cast.hasMatch(lines[i])) {
          offenders.add('${file.path}:${i + 1}  ${lines[i].trim()}');
        }
      }
    }

    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });

  test('no late field that is read before it is set', () {
    // `late` without an initializer throws when read too early; the screens
    // use `late final x = …` (lazy, with a value) and nothing else.
    final bare = RegExp(r'\blate\s+(?:final\s+)?[\w<>?, ]+\s+\w+\s*;');
    final offenders = <String>[];
    for (final file in sources) {
      final lines = codeOf(file).split('\n');
      for (var i = 0; i < lines.length; i++) {
        if (bare.hasMatch(lines[i])) {
          offenders.add('${file.path}:${i + 1}  ${lines[i].trim()}');
        }
      }
    }
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });
}
