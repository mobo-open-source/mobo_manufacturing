import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/BoM/model/bom_models.dart';
import 'package:mobo_manufacturing_app/WorkCenters/model/work_center_models.dart';
import 'package:mobo_manufacturing_app/WorkCenters/service/work_center_payload.dart';
import 'package:mobo_manufacturing_app/WorkCenters/service/work_center_schema.dart';

import '../BoM/bom_fixtures.dart';
import 'work_center_fixtures.dart';

WorkCenterDraft validDraft() => WorkCenterDraft(
  name: 'Assembly',
  calendarId: 2,
  calendarName: 'Standard 40 hours/week',
  companyId: 1,
);

void main() {
  group('what is wrong with a draft', () {
    final v18 = workCenterSchemaFor(OdooVersion.v18);
    final v19 = workCenterSchemaFor(OdooVersion.v19);

    test('a valid one has nothing wrong', () {
      expect(WorkCenterPayload.validate(validDraft(), v18), isEmpty);
    });

    test('a name and working hours are required', () {
      final problems = WorkCenterPayload.validate(
        WorkCenterDraft(name: '   '),
        v18,
      );

      expect(
        problems.keys,
        containsAll([WorkCenterFormField.name, WorkCenterFormField.calendar]),
      );
    });

    test(
      'the time efficiency must be above zero (CHECK(time_efficiency>0))',
      () {
        for (final bad in [0.0, -5.0]) {
          final draft = validDraft()..timeEfficiency = bad;
          expect(
            WorkCenterPayload.validate(draft, v18).keys,
            contains(WorkCenterFormField.timeEfficiency),
          );
        }
        expect(
          WorkCenterPayload.validate(validDraft()..timeEfficiency = 0.5, v18),
          isEmpty,
        );
      },
    );

    test('the OEE target is a percentage', () {
      for (final bad in [-1.0, 100.5]) {
        expect(
          WorkCenterPayload.validate(validDraft()..oeeTarget = bad, v18).keys,
          contains(WorkCenterFormField.oeeTarget),
        );
      }
      expect(
        WorkCenterPayload.validate(validDraft()..oeeTarget = 0, v18),
        isEmpty,
      );
      expect(
        WorkCenterPayload.validate(validDraft()..oeeTarget = 100, v18),
        isEmpty,
      );
    });

    test('the capacity must be strictly positive — where there is one', () {
      final draft = validDraft()..defaultCapacity = 0;

      expect(
        WorkCenterPayload.validate(draft, v18).keys,
        contains(WorkCenterFormField.defaultCapacity),
      );
      // Odoo 19 has no such field, so there is nothing to refuse.
      expect(WorkCenterPayload.validate(draft, v19), isEmpty);
    });

    test('a work center cannot be an alternative of itself', () {
      final draft = validDraft()..alternatives = [BomChoice(7, 'Me')];

      expect(
        WorkCenterPayload.validate(draft, v18, selfId: 7).keys,
        contains(WorkCenterFormField.name),
      );
      expect(WorkCenterPayload.validate(draft, v18, selfId: 8), isEmpty);
      // A new one has no id yet to be its own alternative.
      expect(WorkCenterPayload.validate(draft, v18), isEmpty);
    });

    test('a capacity needs a product up to Odoo 18, not from 19', () {
      final draft = validDraft()
        ..capacities = [const WorkCenterCapacity(capacity: 2)];

      expect(
        WorkCenterPayload.validate(draft, v18).keys,
        contains(WorkCenterFormField.capacities),
      );
      expect(WorkCenterPayload.validate(draft, v19), isEmpty);
    });

    test('a capacity cannot be negative', () {
      final draft = validDraft()
        ..capacities = [
          const WorkCenterCapacity(
            productId: 1,
            productName: 'A',
            capacity: -1,
          ),
        ];

      expect(
        WorkCenterPayload.validate(draft, v19).keys,
        contains(WorkCenterFormField.capacities),
      );
    });
  });

  group('what is sent to create', () {
    WorkCenterDraft full() => validDraft()
      ..code = ' AL-1 '
      ..barcode = 'WC-1'
      ..tags = [const WorkCenterTag(3, 'Heavy')]
      ..alternatives = [BomChoice(8, 'Paint')]
      ..timeEfficiency = 85
      ..oeeTarget = 80
      ..defaultCapacity = 2
      ..timeStart = 15
      ..timeStop = 5
      ..costsHour = 42.5
      ..note = 'Main line'
      ..capacities = [
        const WorkCenterCapacity(
          productId: 21,
          productName: 'Table',
          uomName: 'Units',
          capacity: 4,
          timeStart: 10,
          timeStop: 5,
        ),
      ];

    for (final version in OdooVersion.values) {
      test('${version.name}: only the fields the server has', () {
        final values = WorkCenterPayload.create(
          full(),
          workCenterSchemaFor(version),
        );

        expect(values['name'], 'Assembly');
        expect(values['code'], 'AL-1');
        expect(values['resource_calendar_id'], 2);
        expect(values['company_id'], 1);
        expect(values['tag_ids'], [
          [
            6,
            0,
            [3],
          ],
        ]);
        expect(values['alternative_workcenter_ids'], [
          [
            6,
            0,
            [8],
          ],
        ]);
        expect(values['time_efficiency'], 85);
        expect(values['oee_target'], 80);
        expect(values['time_start'], 15);
        expect(values['time_stop'], 5);
        expect(values['costs_hour'], 42.5);
        expect(values['note'], '<p>Main line</p>');

        final oldCapacity =
            version == OdooVersion.v17 || version == OdooVersion.v18;
        expect(values.containsKey('default_capacity'), oldCapacity);
        expect(values.containsKey('barcode'), version == OdooVersion.v20);
      });
    }

    test('a capacity row is sent without its unit, which Odoo derives', () {
      final values = WorkCenterPayload.create(
        full(),
        workCenterSchemaFor(OdooVersion.v20),
      );

      expect(values['capacity_ids'], [
        [
          0,
          0,
          {
            'product_id': 21,
            'capacity': 4.0,
            'time_start': 10.0,
            'time_stop': 5.0,
          },
        ],
      ]);
    });

    test('a capacity for all products has no product (Odoo 19+)', () {
      final draft = validDraft()
        ..capacities = [const WorkCenterCapacity(capacity: 2)];

      final values = WorkCenterPayload.create(
        draft,
        workCenterSchemaFor(OdooVersion.v19),
      );

      expect(
        ((values['capacity_ids'] as List).single as List)[2],
        containsPair('product_id', false),
      );
    });

    test('leaves out what is empty', () {
      final values = WorkCenterPayload.create(
        validDraft()..companyId = null,
        workCenterSchemaFor(OdooVersion.v18),
      );

      expect(values.containsKey('code'), isFalse);
      expect(values.containsKey('note'), isFalse);
      expect(values.containsKey('capacity_ids'), isFalse);
      // The server's own default for the company applies.
      expect(values.containsKey('company_id'), isFalse);
    });
  });

  group('what is sent to update', () {
    final schema = workCenterSchemaFor(OdooVersion.v18);
    final original = WorkCenterDetail.fromJson(
      wcDetailRow(OdooVersion.v18),
      tags: const [WorkCenterTag(3, 'Heavy')],
      alternatives: [BomChoice(8, 'Paint Booth')],
      capacities: const [
        WorkCenterCapacity(
          id: 11,
          productId: 21,
          productName: 'Table',
          capacity: 4,
          timeStart: 10,
          timeStop: 5,
        ),
        WorkCenterCapacity(id: 12, productId: 22, productName: 'Chair'),
      ],
    );

    test('nothing changed is nothing sent', () {
      final same = WorkCenterDraft.fromDetail(original);

      expect(WorkCenterPayload.update(original, same, schema), isEmpty);
      expect(same.sameAs(WorkCenterDraft.fromDetail(original)), isTrue);
    });

    test('only the fields that changed', () {
      final edited = WorkCenterDraft.fromDetail(original)
        ..name = ' Assembly 2 '
        ..timeEfficiency = 90
        ..costsHour = 50;

      expect(WorkCenterPayload.update(original, edited, schema), {
        'name': 'Assembly 2',
        'time_efficiency': 90.0,
        'costs_hour': 50.0,
      });
    });

    test('a cleared code is false, how Odoo says none', () {
      final edited = WorkCenterDraft.fromDetail(original)..code = '';

      expect(WorkCenterPayload.update(original, edited, schema), {
        'code': false,
      });
    });

    test('a company taken off is false', () {
      final edited = WorkCenterDraft.fromDetail(original)..companyId = null;

      expect(WorkCenterPayload.update(original, edited, schema), {
        'company_id': false,
      });
    });

    test('tags and alternatives are replaced as a whole when they change', () {
      final edited = WorkCenterDraft.fromDetail(original)
        ..tags = [
          const WorkCenterTag(3, 'Heavy'),
          const WorkCenterTag(4, 'Wet'),
        ]
        ..alternatives = [];

      expect(WorkCenterPayload.update(original, edited, schema), {
        'tag_ids': [
          [
            6,
            0,
            [3, 4],
          ],
        ],
        'alternative_workcenter_ids': [
          [6, 0, <int>[]],
        ],
      });
    });

    test('the order of the tags is not a change', () {
      final reordered = WorkCenterDraft.fromDetail(original)
        ..tags = [const WorkCenterTag(3, 'Heavy')];

      expect(WorkCenterPayload.update(original, reordered, schema), isEmpty);
    });

    test(
      'a description is compared as text, so markup it cannot show is kept',
      () {
        final untouched = WorkCenterDraft.fromDetail(original);
        expect(WorkCenterPayload.update(original, untouched, schema), isEmpty);

        final edited = WorkCenterDraft.fromDetail(original)..note = 'New text';
        expect(WorkCenterPayload.update(original, edited, schema), {
          'note': '<p>New text</p>',
        });
      },
    );

    test(
      'capacities: update what changed, delete what is gone, add what is new',
      () {
        final edited = WorkCenterDraft.fromDetail(original)
          ..capacities = [
            original.capacities.first.copyWith(capacity: 6),
            const WorkCenterCapacity(
              productId: 23,
              productName: 'Desk',
              capacity: 1,
            ),
          ];

        final values = WorkCenterPayload.update(original, edited, schema);
        final commands = values['capacity_ids'] as List;

        expect(commands, [
          [2, 12, 0],
          [
            1,
            11,
            {
              'product_id': 21,
              'capacity': 6.0,
              'time_start': 10.0,
              'time_stop': 5.0,
            },
          ],
          [
            0,
            0,
            {
              'product_id': 23,
              'capacity': 1.0,
              'time_start': 0.0,
              'time_stop': 0.0,
            },
          ],
        ]);
      },
    );

    test('a server without the capacity model gets no capacity commands', () {
      // `fields_get` of the capacity model failed: the probe leaves it empty.
      final bare = WorkCenterSchema.fromFieldsGet(
        workcenter: workCenterFieldsFor(OdooVersion.v18),
        capacity: const {},
      );
      expect(bare.hasCapacities, isFalse);

      final edited = WorkCenterDraft.fromDetail(original)
        ..capacities = []
        ..name = 'Renamed';

      expect(WorkCenterPayload.update(original, edited, bare), {
        'name': 'Renamed',
      });
      expect(
        WorkCenterPayload.create(
          validDraft()
            ..capacities = [
              const WorkCenterCapacity(productId: 1, capacity: 1),
            ],
          bare,
        ).containsKey('capacity_ids'),
        isFalse,
      );
    });
  });

  group('whether the draft changed', () {
    test('a clone is the same until something is touched', () {
      final draft = validDraft();
      final clone = draft.clone();

      expect(draft.sameAs(clone), isTrue);
      clone.name = 'Other';
      expect(draft.sameAs(clone), isFalse);
    });

    test('spaces around text are not a change', () {
      final draft = validDraft();
      final clone = draft.clone()..name = '  Assembly  ';

      expect(draft.sameAs(clone), isTrue);
    });

    test('changing a capacity row is a change', () {
      final draft = validDraft()
        ..capacities = [const WorkCenterCapacity(capacity: 1)];
      final clone = draft.clone();
      clone.capacities[0] = clone.capacities[0].copyWith(capacity: 2);

      expect(draft.sameAs(clone), isFalse);
    });
  });
}
