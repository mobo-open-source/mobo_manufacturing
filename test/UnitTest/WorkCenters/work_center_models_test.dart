import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/WorkCenters/model/work_center_models.dart';

import '../BoM/bom_fixtures.dart';
import 'work_center_fixtures.dart';

void main() {
  group('the description Odoo keeps as HTML', () {
    test('reads as plain text, a line per paragraph', () {
      expect(
        htmlToPlainText('<p>Main line</p><p>Second shift only</p>'),
        'Main line\nSecond shift only',
      );
      expect(htmlToPlainText('One<br>Two<br/>Three'), 'One\nTwo\nThree');
    });

    test('drops the markup and decodes entities', () {
      expect(
        htmlToPlainText('<div><b>Fast</b> &amp; &lt;cheap&gt;&nbsp;line</div>'),
        'Fast & <cheap> line',
      );
    });

    test('lines start at the left, without the source indentation', () {
      // Odoo's demo "Parts" instruction (mrp_workorder_demo_stool.xml).
      const note = '''
            <p>Make sure all parts that you need are in front of you : </p>
            <ul>
                <li>1x Stool Top </li>
                <li>4x Stool\t\tFoot </li>
            </ul>
            <p><img src="/mrp_workorder/static/img/qp_stool_1.jpeg"></p>''';
      expect(
        htmlToPlainText(note),
        'Make sure all parts that you need are in front of you :\n'
        '1x Stool Top\n'
        '4x Stool Foot',
      );
    });

    test('is empty for nothing', () {
      expect(htmlToPlainText(false), '');
      expect(htmlToPlainText(null), '');
      expect(htmlToPlainText(''), '');
      expect(htmlToPlainText('  <p></p> '), '');
    });

    test('is written back as escaped paragraphs', () {
      expect(
        plainTextToHtml('Line one\nLine <two> & more'),
        '<p>Line one</p>'
        '<p>Line &lt;two&gt; &amp; more</p>',
      );
    });

    test('empty text is false, how Odoo says nothing', () {
      expect(plainTextToHtml('  \n '), false);
    });

    test('survives a round trip', () {
      const text = 'Main line\nSecond shift & night';
      expect(htmlToPlainText(plainTextToHtml(text)), text);
    });
  });

  group('a list row', () {
    test('is read from search_read', () {
      final item = WorkCenterItem.fromJson(
        wcRow(
          7,
          'Assembly',
          code: 'A-1',
          state: 'blocked',
          tags: [3, 4],
          count: 9,
          ready: 4,
          progress: 2,
          late: 1,
          oee: 78.4,
          company: 'My Company',
        ),
      );

      expect(item?.id, 7);
      expect(item?.name, 'Assembly');
      expect(item?.code, 'A-1');
      expect(item?.state, WorkCenterState.blocked);
      expect(item?.tagIds, [3, 4]);
      expect(item?.total, 9);
      expect(item?.ready, 4);
      expect(item?.inProgress, 2);
      expect(item?.late, 1);
      expect(item?.companyName, 'My Company');
      expect(item?.belowTarget, isTrue);
    });

    test('falls back for what Odoo leaves out as false', () {
      final item = WorkCenterItem.fromJson({
        'id': 3,
        'name': false,
        'code': false,
        'working_state': false,
        'company_id': false,
      });

      expect(item?.name, 'Work center 3');
      expect(item?.code, '');
      expect(item?.state, WorkCenterState.idle);
      expect(item?.companyName, '');
      expect(item?.active, isTrue);
    });

    test('an archived row says so', () {
      expect(
        WorkCenterItem.fromJson(wcRow(1, 'Old', active: false))?.active,
        isFalse,
      );
    });

    test('a row with no id is not a row', () {
      expect(WorkCenterItem.fromJson({'name': 'x'}), isNull);
      expect(WorkCenterItem.fromJson({'id': 'seven'}), isNull);
    });

    test('takes the names of its tags once they are known', () {
      final item = WorkCenterItem.fromJson(
        wcRow(1, 'A', tags: [3, 9]),
      )?.withTags({3: const WorkCenterTag(3, 'Heavy', color: 2)});

      // A tag that cannot be named is left out, not shown as an id.
      expect(item?.tags, [const WorkCenterTag(3, 'Heavy', color: 2)]);
      expect(item?.tagIds, [3, 9]);
    });
  });

  group('a product capacity', () {
    Map<String, dynamic> row(String uomField) => {
      'id': 11,
      'product_id': [21, 'Table'],
      uomField: [1, 'Units'],
      'capacity': 4.0,
      'time_start': 10.0,
      'time_stop': 5.0,
    };

    test('reads the unit under either name', () {
      for (final field in ['product_uom_id', 'uom_id']) {
        final capacity = WorkCenterCapacity.fromJson(row(field));
        expect(capacity?.uomName, 'Units', reason: field);
        expect(capacity?.productId, 21);
        expect(capacity?.capacity, 4);
      }
    });

    test('has no product when it holds for all of them (Odoo 19+)', () {
      final capacity = WorkCenterCapacity.fromJson({
        ...row('uom_id'),
        'product_id': false,
      });

      expect(capacity?.productId, isNull);
      expect(capacity?.productName, '');
    });

    test('copyWith can clear the product', () {
      const base = WorkCenterCapacity(productId: 1, productName: 'A');

      final cleared = base.copyWith(clearProduct: true);
      expect(cleared.productId, isNull);
      expect(cleared.productName, '');
      expect(base.copyWith(capacity: 3).productId, 1);
    });
  });

  group('one whole work center', () {
    for (final version in OdooVersion.values) {
      test('${version.name}: is read from its header row', () {
        final detail = WorkCenterDetail.fromJson(
          wcDetailRow(version),
          tags: const [WorkCenterTag(3, 'Heavy', color: 2)],
        );

        expect(detail.name, 'Assembly Line');
        expect(detail.calendarName, 'Standard 40 hours/week');
        expect(detail.companyName, 'My Company');
        expect(detail.timeEfficiency, 85);
        expect(detail.note, 'Main line\nSecond shift only');
        expect(detail.oee, 78.4);
        expect(detail.blockedTime, 3.5);
        expect(detail.load, 600);
        expect(detail.performance, 92);
        expect(detail.state, WorkCenterState.running);
        // The capacity of the whole work center is Odoo 17 and 18's.
        expect(
          detail.defaultCapacity,
          version == OdooVersion.v17 || version == OdooVersion.v18 ? 2.0 : null,
        );
        expect(detail.barcode, version == OdooVersion.v20 ? 'WC-0007' : '');
      });
    }

    test('a missing efficiency is the 100% Odoo defaults to', () {
      expect(WorkCenterDetail.fromJson({'id': 1}).timeEfficiency, 100);
    });
  });

  group('how times are written', () {
    test('minutes as hours and minutes', () {
      expect(formatWorkMinutes(0), '0 min');
      expect(formatWorkMinutes(-5), '0 min');
      expect(formatWorkMinutes(45), '45 min');
      expect(formatWorkMinutes(60), '1 h');
      expect(formatWorkMinutes(150), '2 h 30 min');
      expect(formatWorkMinutes(89.6), '1 h 30 min');
    });

    test('hours without needless zeros', () {
      expect(formatWorkHours(0), '0');
      expect(formatWorkHours(3), '3');
      expect(formatWorkHours(3.5), '3.5');
      expect(formatWorkHours(3.456), '3.46');
    });
  });
}
