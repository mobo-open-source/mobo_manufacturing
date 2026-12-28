import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/core/company/providers/company_provider.dart';
import 'package:mobo_manufacturing_app/core/company/session/company_session_manager.dart';

/// Odoo's web client starts with only the active company ticked, so every count
/// is that company's. Starting from all of the user's companies made Mobo's
/// numbers a sum over companies while its header named one.
void main() {
  List<int> initial({
    List<int> user = const [1, 2, 3],
    List<int> restored = const [],
    int? active,
    bool dropLegacyDefault = false,
  }) => CompanyProvider.initialAllowedCompanies(
    userCompanyIds: user,
    restored: restored,
    active: active,
    dropLegacyDefault: dropLegacyDefault,
  );

  test('with nothing stored, only the active company is allowed', () {
    expect(initial(active: 2), [2]);
  });

  test(
    'the first company stands in when the active one is not the user\'s',
    () {
      expect(initial(active: 9), [1]);
      expect(initial(active: null), [1]);
    },
  );

  test('a choice the user made is kept, in the order it was stored', () {
    expect(initial(restored: [3, 1], active: 1), [3, 1]);
  });

  test('companies the user no longer belongs to are dropped from it', () {
    expect(initial(restored: [3, 9], active: 3), [3]);
  });

  test(
    'a stored choice of only dead companies falls back to the active one',
    () {
      expect(initial(restored: [8, 9], active: 2), [2]);
    },
  );
  group('what an earlier build stored', () {
    test('every company stored is the old default: it becomes the active '
        'company, once', () {
      expect(initial(restored: [1, 2, 3], active: 2, dropLegacyDefault: true), [
        2,
      ]);
    });

    test('after that, every company stored is a choice and is kept', () {
      expect(initial(restored: [1, 2, 3], active: 2), [1, 2, 3]);
    });

    test('some of the companies stored is a choice, whenever it is read', () {
      expect(initial(restored: [1, 3], active: 1, dropLegacyDefault: true), [
        1,
        3,
      ]);
    });

    test('a user with one company is on it either way', () {
      expect(
        initial(user: [5], restored: [5], active: 5, dropLegacyDefault: true),
        [5],
      );
    });
  });

  group('signing in again keeps the companies the user chose', () {
    List<int> chosen(List<String> stored, {List<int> user = const [1, 2, 3]}) =>
        CompanySessionManager.chosenCompanies(
          userCompanies: user,
          stored: stored,
        );

    test('the stored ones, in their order', () {
      expect(chosen(['3', '1']), [3, 1]);
    });

    test('ones that are not the user\'s, or not numbers, are dropped', () {
      expect(chosen(['2', '9', 'x', '']), [2]);
    });

    test(
      'nothing stored leaves nothing chosen, so the server\'s list stands',
      () {
        expect(chosen(const []), isEmpty);
      },
    );
  });
}
