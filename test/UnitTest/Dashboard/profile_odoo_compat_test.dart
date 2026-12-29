import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/Dashboard/models/profile.dart';
import 'package:mobo_manufacturing_app/Dashboard/providers/profile_provider.dart';
import 'package:mobo_manufacturing_app/Dashboard/services/profile_service.dart';

/// `res.users` rows as `search_read` returns them. Empty char fields come back
/// as the bool `false`, and so do empty many2one fields.
const _row17 = {
  'id': 7,
  'name': 'Ada',
  'phone': false,
  'email': 'ada@example.com',
  'contact_address': 'Main St',
  'company_id': [1, 'My Company'],
  'street': 'Main St',
  'street2': false,
  'state_id': false,
  'country_id': [233, 'United States'],
  'image_1920': false,
  'website': false,
  'function': 'Operator',
  'mobile': '+1 555 0100',
};

void main() {
  group('ProfileService.profileFields', () {
    test('asks for no mobile field at all when the server defines none', () {
      // Odoo 19/20 without hr: `res.partner.mobile` is gone and `mobile_phone`
      // does not exist, so naming either makes search_read raise "Invalid
      // field" and the whole profile comes back empty.
      final fields = ProfileService.profileFields();

      expect(fields, isNot(contains('mobile')));
      expect(fields, isNot(contains('mobile_phone')));
      expect(
        fields,
        containsAll(<String>['id', 'name', 'email', 'image_1920']),
      );
    });

    test('asks only for the mobile field the server resolved', () {
      final partnerMobile = ProfileService.profileFields(mobileField: 'mobile');
      expect(partnerMobile, contains('mobile'));
      expect(partnerMobile, isNot(contains('mobile_phone')));

      final hrMobile = ProfileService.profileFields(
        mobileField: 'mobile_phone',
      );
      expect(hrMobile, contains('mobile_phone'));
      expect(hrMobile, isNot(contains('mobile')));
    });
  });

  group('Profile.fromJson mobile', () {
    test('reads res.partner.mobile (Odoo 17/18)', () {
      expect(Profile.fromJson({..._row17}).mobile, '+1 555 0100');
    });

    test('reads res.users.mobile_phone when that is what was requested', () {
      final json = {..._row17}
        ..remove('mobile')
        ..['mobile_phone'] = '+1 555 0199';
      expect(Profile.fromJson(json).mobile, '+1 555 0199');
    });

    test('is empty when no mobile key came back, or it is false', () {
      final none = {..._row17}..remove('mobile');
      expect(Profile.fromJson(none).mobile, '');
      expect(Profile.fromJson({..._row17, 'mobile': false}).mobile, '');
      expect(
        Profile.fromJson({
          ..._row17,
          'mobile': false,
          'mobile_phone': false,
        }).mobile,
        '',
      );
    });

    test('maps false chars and false many2ones to empty values', () {
      final profile = Profile.fromJson({..._row17});
      expect(profile.phone, '');
      expect(profile.street2, '');
      expect(profile.image, '');
      expect(profile.state, '');
      expect(profile.stateId, 0);
      expect(profile.country, 'United States');
      expect(profile.countryId, 233);
      expect(profile.company, 'My Company');
    });
  });

  group('ProfileProvider.isEmployeeBacked', () {
    test('detects Odoo 17-19 `related` fields (string form)', () {
      expect(
        ProfileProvider.isEmployeeBacked({
          'type': 'char',
          'related': 'employee_id.work_phone',
        }),
        isTrue,
      );
    });

    test('detects `related` serialised as a list', () {
      expect(
        ProfileProvider.isEmployeeBacked({
          'type': 'char',
          'related': ['employee_id', 'mobile_phone'],
        }),
        isTrue,
      );
    });

    test('detects Odoo 20 compute+inverse fields through `depends`', () {
      // hr's `related_employee_field` in Odoo 20: no `related` any more.
      expect(
        ProfileProvider.isEmployeeBacked({
          'type': 'char',
          'depends': ['employee_id.work_phone'],
        }),
        isTrue,
      );
    });

    test('leaves plain res.users / res.partner fields alone', () {
      expect(ProfileProvider.isEmployeeBacked(null), isFalse);
      expect(ProfileProvider.isEmployeeBacked({'type': 'char'}), isFalse);
      expect(
        ProfileProvider.isEmployeeBacked({
          'type': 'char',
          'related': 'partner_id.name',
          'depends': ['partner_id.name'],
        }),
        isFalse,
      );
      // `employee_ids` (the one2many) is not the single linked employee.
      expect(
        ProfileProvider.isEmployeeBacked({
          'type': 'integer',
          'depends': ['employee_ids'],
        }),
        isFalse,
      );
      expect(
        ProfileProvider.isEmployeeBacked({
          'type': 'char',
          'related': 'employee_ids.work_phone',
        }),
        isFalse,
      );
    });
  });
}
