import 'dart:async';

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/shared/widgets/saving_overlay.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_manufacturing_app/BoM/pages/bom_detail_page.dart';
import 'package:mobo_manufacturing_app/BoM/service/bom_overview_service.dart';
import 'package:mobo_manufacturing_app/BoM/service/bom_service.dart';
import 'package:mobo_manufacturing_app/BoM/widgets/bom_sections.dart';
import 'package:mobo_manufacturing_app/BoM/widgets/bom_shimmer.dart';
import 'package:mobo_manufacturing_app/core/company/services/connectivity_service.dart';
import 'package:odoo_rpc/odoo_rpc.dart';

import 'bom_fixtures.dart';
import 'bom_harness.dart';

/// The read-only screen of one bill of materials: loading, failing, the
/// sections it shows and the actions a manager gets.
void main() {
  late FakeOdoo odoo;
  late int serverNumber;

  const manager = {
    'mrp.group_mrp_manager',
    'mrp.group_mrp_routings',
    'mrp.group_mrp_byproducts',
  };

  setUp(() {
    BomService.clearCache();
    odoo = FakeOdoo();
    serverNumber = DateTime.now().microsecondsSinceEpoch;
  });

  /// Switches to a tab of the Components / Operations / By-products card.
  Future<void> openTab(WidgetTester tester, String label) async {
    // A third pill may be past the edge of the (sideways scrolling) pill row.
    await tester.ensureVisible(find.text(label));
    await tester.pump();
    await tester.tap(find.text(label));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
  }

  BomService service(Set<String> groups) =>
      serviceFor(odoo, server: 'detail-$serverNumber', groups: groups);

  /// Opens the screen from a button, so that what it pops with can be read.
  Future<ValueNotifier<Object?>> openDetail(
    WidgetTester tester, {
    Set<String> groups = manager,
    int bomId = 7,
  }) async {
    usePhoneScreen(tester);
    final result = ValueNotifier<Object?>('not popped');
    final svc = service(groups);

    await tester.pumpWidget(
      bomApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  result.value = await Navigator.of(context).push<bool>(
                    MaterialPageRoute(
                      builder: (_) => BomDetailPage(bomId: bomId, service: svc),
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    return result;
  }

  testWidgets('shows a skeleton while loading', (tester) async {
    installSchema(odoo, OdooVersion.v18);
    final pending = Pending<List<Map<String, dynamic>>>();
    installBom(odoo, OdooVersion.v18);
    odoo.on('mrp.bom.search_read', (_) => pending.future);

    await openDetail(tester);
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(BomFormShimmer), findsOneWidget);
    expect(find.byType(BomTabsCard), findsNothing);

    pending.complete([bomHeader(version: OdooVersion.v18)]);
    await settle(tester);

    expect(find.byType(BomFormShimmer), findsNothing);
    expect(find.byType(BomTabsCard), findsOneWidget);
  });

  group('content', () {
    for (final version in OdooVersion.values) {
      testWidgets('reads a bill of materials from Odoo ${version.name}', (
        tester,
      ) async {
        installSchema(odoo, version);
        installBom(odoo, version);

        await openDetail(tester);
        await settle(tester);

        expect(find.text('Table'), findsOneWidget);
        expect(find.text('Manufacture'), findsOneWidget);
        expect(find.text('T-1'), findsOneWidget);
        expect(find.text('2 Units'), findsOneWidget);

        // Components: the manufacturing order's clean data table.
        expect(find.byType(DataTable), findsOneWidget);
        expect(find.text('Product'), findsOneWidget);
        expect(find.text('Wood'), findsOneWidget);
        expect(find.text('4.00'), findsOneWidget);

        // Operations: cards like the work orders of a manufacturing order.
        await openTab(tester, 'Operations');
        expect(find.text('Operation: Assemble'), findsOneWidget);
        expect(find.text('Work Center: Bench'), findsOneWidget);
        expect(find.text('Expected Duration: 01:30'), findsOneWidget);

        await openTab(tester, 'By-products');
        expect(find.text('Sawdust'), findsOneWidget);
        expect(find.text('1.00'), findsOneWidget);
        expect(find.text('10.00'), findsOneWidget);

        expect(find.text('3 days'), findsOneWidget);
        expect(find.text('1 day'), findsOneWidget);
      });
    }

    // Odoo 20 removed the consumption setting, so its screen must not offer a
    // field the server does not have.
    testWidgets('consumption is shown on 18 and not on 20', (tester) async {
      installSchema(odoo, OdooVersion.v18);
      installBom(odoo, OdooVersion.v18);
      await openDetail(tester);
      await settle(tester);
      await tester.scrollUntilVisible(
        find.text('Manufacturing Lead Time'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Flexible Consumption'), findsOneWidget);
      expect(find.text('Allowed with warning'), findsOneWidget);
    });

    testWidgets('consumption is not shown on 20', (tester) async {
      installSchema(odoo, OdooVersion.v20);
      installBom(odoo, OdooVersion.v20);
      await openDetail(tester);
      await settle(tester);
      await tester.scrollUntilVisible(
        find.text('Manufacturing Lead Time'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Flexible Consumption'), findsNothing);
    });

    testWidgets('an archived BoM says so', (tester) async {
      installSchema(odoo, OdooVersion.v18);
      installBom(odoo, OdooVersion.v18, active: false);

      await openDetail(tester);
      await settle(tester);

      expect(find.text('Archived'), findsOneWidget);
    });

    // A kit is only exploded into its components, so Odoo hides by-products
    // and the production settings for it.
    testWidgets('a kit has no by-products or production settings', (
      tester,
    ) async {
      installSchema(odoo, OdooVersion.v18);
      installBom(odoo, OdooVersion.v18, type: 'phantom');

      await openDetail(tester);
      await settle(tester);

      expect(find.text('Kit'), findsOneWidget);
      expect(find.byType(BomTabsCard), findsOneWidget);
      expect(find.text('Operations'), findsOneWidget);
      expect(find.text('By-products'), findsNothing);
      expect(find.text('Miscellaneous'), findsNothing);
    });

    testWidgets('a component made from its own BoM is marked', (tester) async {
      installSchema(odoo, OdooVersion.v18);
      installBom(
        odoo,
        OdooVersion.v18,
        lines: [
          {
            'id': 1,
            'product_id': [21, 'Wood'],
            'product_tmpl_id': [20, 'Wood'],
            'product_qty': 4.0,
            'product_uom_id': [1, 'Units'],
            'sequence': 1,
            'operation_id': [9, 'Assemble'],
            'child_bom_id': [3, 'Wood BoM'],
          },
        ],
      );

      await openDetail(tester);
      await settle(tester);

      expect(find.text('Sub-assembly · Consumed in Assemble'), findsOneWidget);
    });

    // Odoo hides the Operations and By-products tabs until the settings are
    // on; a record that already has some must still show them.
    testWidgets('sections behind a group show once they hold something', (
      tester,
    ) async {
      installSchema(odoo, OdooVersion.v18);
      installBom(odoo, OdooVersion.v18);

      await openDetail(tester, groups: {'mrp.group_mrp_manager'});
      await settle(tester);

      expect(find.text('Operations'), findsOneWidget);
      expect(find.text('By-products'), findsOneWidget);
    });

    testWidgets('an empty section says it is empty', (tester) async {
      installSchema(odoo, OdooVersion.v18);
      installBom(odoo, OdooVersion.v18, lines: const []);

      await openDetail(tester);
      await settle(tester);

      expect(find.text('No components yet'), findsOneWidget);
    });
  });

  group('failing', () {
    testWidgets('says why, and Retry loads it again', (tester) async {
      installSchema(odoo, OdooVersion.v18);
      installBom(odoo, OdooVersion.v18);
      var failing = true;
      odoo.on('mrp.bom.search_read', (_) {
        if (failing) throw TimeoutException('slow');
        return [bomHeader(version: OdooVersion.v18)];
      });

      await openDetail(tester);
      await settle(tester);

      expect(find.text('Something went wrong'), findsOneWidget);
      expect(
        find.text('The server took too long to answer. Please try again.'),
        findsOneWidget,
      );

      failing = false;
      await tester.tap(find.text('Retry'));
      await settle(tester);

      expect(find.text('Table'), findsOneWidget);
    });

    testWidgets('a record that is gone says so', (tester) async {
      installSchema(odoo, OdooVersion.v18);
      installBom(odoo, OdooVersion.v18);
      odoo.on('mrp.bom.search_read', (_) => <dynamic>[]);

      await openDetail(tester);
      await settle(tester);

      expect(find.textContaining('could not be found'), findsOneWidget);
    });

    testWidgets('offline says so, in words', (tester) async {
      installSchema(odoo, OdooVersion.v18);
      installBom(odoo, OdooVersion.v18);
      usePhoneScreen(tester);

      final svc = serviceFor(
        odoo,
        server: 'detail-offline-$serverNumber',
        groups: manager,
        ensureOnline: () async => throw NoInternetException('x'),
      );
      await tester.pumpWidget(
        bomApp(home: BomDetailPage(bomId: 7, service: svc)),
      );
      await settle(tester);

      expect(find.text('Something went wrong'), findsOneWidget);
      expect(
        find.text(
          'No internet connection. Please check your network and try again.',
        ),
        findsOneWidget,
      );
      expect(odoo.calls, isEmpty);
    });
  });

  group('who may change it', () {
    setUp(() {
      installSchema(odoo, OdooVersion.v18);
      installBom(odoo, OdooVersion.v18);
    });

    testWidgets('a manager can edit and has the menu', (tester) async {
      await openDetail(tester);
      await settle(tester);

      expect(find.byTooltip('Edit Bill of Materials'), findsOneWidget);
      expect(find.byIcon(Icons.more_vert), findsOneWidget);
    });

    testWidgets('a manufacturing user can only read', (tester) async {
      await openDetail(tester, groups: {'mrp.group_mrp_user'});
      await settle(tester);

      expect(find.text('Table'), findsOneWidget);
      expect(find.byTooltip('Edit Bill of Materials'), findsNothing);

      // Reading the overview needs no right to change anything: the menu is
      // there, with the download alone.
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Download Overview'), findsOneWidget);
      expect(find.text('Duplicate'), findsNothing);
      expect(find.text('Archive'), findsNothing);
      expect(find.text('Delete'), findsNothing);
    });

    testWidgets('a manager has the download first, then the changes', (
      tester,
    ) async {
      await openDetail(tester);
      await settle(tester);

      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final order = [
        for (final label in [
          'Download Overview',
          'Duplicate',
          'Archive',
          'Delete',
        ])
          tester.getTopLeft(find.text(label)).dy,
      ];
      expect(order, orderedEquals([...order]..sort()));
      expect(find.text('Download Overview'), findsOneWidget);
    });
  });

  group('download overview', () {
    final pdfBytes = Uint8List.fromList(utf8.encode('%PDF-1.7 overview'));

    setUp(() {
      installSchema(odoo, OdooVersion.v18);
      installBom(odoo, OdooVersion.v18);
    });

    /// Opens the screen with a fake server for the report and a fake save
    /// dialog.
    Future<ValueNotifier<Object?>> openWith(
      WidgetTester tester, {
      required BomHttpGet get,
      required BomPdfSaver save,
      Set<String> groups = manager,
    }) async {
      usePhoneScreen(tester);
      final result = ValueNotifier<Object?>('not popped');
      final svc = service(groups);
      final overview = BomOverviewService(
        get: get,
        session: () async => const BomReportSession(
          baseUrl: 'https://odoo.example.com',
          sessionId: 'sid',
          companyIds: [1],
        ),
        ensureOnline: () async {},
      );

      await tester.pumpWidget(
        bomApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    result.value = await Navigator.of(context).push<bool>(
                      MaterialPageRoute(
                        builder: (_) => BomDetailPage(
                          bomId: 7,
                          service: svc,
                          overview: overview,
                          savePdf: save,
                        ),
                      ),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await settle(tester);
      return result;
    }

    Future<void> chooseDownload(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Download Overview'));
      await tester.pump();
    }

    testWidgets('downloads Odoo\'s report and saves it as a PDF', (
      tester,
    ) async {
      Uri? asked;
      String? savedAs;
      Uint8List? saved;
      await openWith(
        tester,
        get: (url, headers) async {
          asked = url;
          return BomHttpResponse(200, pdfBytes);
        },
        save: ({required fileName, required bytes}) async {
          savedAs = fileName;
          saved = bytes;
          return '/storage/$fileName';
        },
      );

      await chooseDownload(tester);
      await settle(tester);

      expect(asked!.path, '/report/pdf/mrp.report_bom_structure/7');
      expect(jsonDecode(asked!.queryParameters['context']!), {
        'allowed_company_ids': [1],
      });
      // Named after the product, and the bytes are the server's, untouched.
      expect(savedAs, 'BoM_Overview_Table.pdf');
      expect(saved, pdfBytes);
      expect(find.text('Overview saved'), findsOneWidget);
    });

    testWidgets('a bill of materials with nothing in it is not downloaded: '
        'Odoo would print only "No data available"', (tester) async {
      odoo.on('mrp.bom.line.search_read', (_) => <Map<String, dynamic>>[]);
      odoo.on('mrp.bom.byproduct.search_read', (_) => <Map<String, dynamic>>[]);
      odoo.on(
        'mrp.routing.workcenter.search_read',
        (_) => <Map<String, dynamic>>[],
      );
      var asked = 0;
      await openWith(
        tester,
        get: (url, headers) async {
          asked++;
          return BomHttpResponse(200, pdfBytes);
        },
        save: ({required fileName, required bytes}) async => '/x',
      );

      await chooseDownload(tester);
      await settle(tester);

      expect(asked, 0);
      expect(
        find.text(
          'This bill of materials has no components or operations, so there '
          'is nothing to show in its overview.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('a user who may only read can download it too', (tester) async {
      var saves = 0;
      await openWith(
        tester,
        groups: {'mrp.group_mrp_user'},
        get: (url, headers) async => BomHttpResponse(200, pdfBytes),
        save: ({required fileName, required bytes}) async {
          saves++;
          return '/x';
        },
      );

      await chooseDownload(tester);
      await settle(tester);

      expect(saves, 1);
    });

    testWidgets('blocks the screen while the server makes the PDF', (
      tester,
    ) async {
      final pending = Pending<BomHttpResponse>();
      await openWith(
        tester,
        get: (url, headers) => pending.future,
        save: ({required fileName, required bytes}) async => '/x',
      );

      await chooseDownload(tester);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(SavingProgressBar), findsOneWidget);

      pending.complete(BomHttpResponse(200, pdfBytes));
      await settle(tester);
      expect(find.byType(SavingProgressBar), findsNothing);
    });

    // Nothing was written on the server, so the list behind need not refresh.
    testWidgets('does not mark the record as changed', (tester) async {
      final result = await openWith(
        tester,
        get: (url, headers) async => BomHttpResponse(200, pdfBytes),
        save: ({required fileName, required bytes}) async => '/x',
      );

      await chooseDownload(tester);
      await settle(tester);
      await tester.tap(find.byIcon(HugeIcons.strokeRoundedArrowLeft01));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(result.value, false);
    });

    testWidgets('a dismissed save dialog is not an error', (tester) async {
      await openWith(
        tester,
        get: (url, headers) async => BomHttpResponse(200, pdfBytes),
        save: ({required fileName, required bytes}) async => null,
      );

      await chooseDownload(tester);
      await settle(tester);

      expect(find.text('Overview saved'), findsNothing);
      expect(find.text('Could not save the overview.'), findsNothing);
      expect(find.text('Table'), findsOneWidget);
    });

    testWidgets('a failed save says so', (tester) async {
      await openWith(
        tester,
        get: (url, headers) async => BomHttpResponse(200, pdfBytes),
        save: ({required fileName, required bytes}) async =>
            throw const FormatException('disk full'),
      );

      await chooseDownload(tester);
      await settle(tester);

      expect(find.text('Could not save the overview.'), findsOneWidget);
      expect(find.text('Overview saved'), findsNothing);
    });

    // The usual reason: a server with no wkhtmltopdf. Odoo says so; the person
    // must read that, and nothing is saved.
    testWidgets('shows the server\'s reason when it cannot make the PDF', (
      tester,
    ) async {
      var saves = 0;
      await openWith(
        tester,
        get: (url, headers) async => BomHttpResponse(
          500,
          Uint8List.fromList(
            utf8.encode(
              '{&quot;code&quot;: 200, &quot;message&quot;: &quot;Odoo Server '
              'Error&quot;, &quot;data&quot;: {&quot;message&quot;: '
              '&quot;Unable to find Wkhtmltopdf on this system.&quot;}}',
            ),
          ),
        ),
        save: ({required fileName, required bytes}) async {
          saves++;
          return '/x';
        },
      );

      await chooseDownload(tester);
      await settle(tester);

      expect(find.textContaining('Unable to find Wkhtmltopdf'), findsOneWidget);
      expect(saves, 0);
      expect(find.text('Table'), findsOneWidget);
    });

    testWidgets('offline says so and the screen stays usable', (tester) async {
      usePhoneScreen(tester);
      final svc = service(manager);
      final overview = BomOverviewService(
        get: (url, headers) async => BomHttpResponse(200, pdfBytes),
        session: () async =>
            const BomReportSession(baseUrl: 'https://x.test', sessionId: 's'),
        ensureOnline: () async => throw NoInternetException('x'),
      );
      await tester.pumpWidget(
        bomApp(
          home: BomDetailPage(
            bomId: 7,
            service: svc,
            overview: overview,
            savePdf: ({required fileName, required bytes}) async => '/x',
          ),
        ),
      );
      await settle(tester);

      await chooseDownload(tester);
      await settle(tester);

      expect(
        find.text(
          'No internet connection. Please check your network and try again.',
        ),
        findsOneWidget,
      );
      expect(find.text('Table'), findsOneWidget);
    });
  });

  group('actions', () {
    setUp(() {
      installSchema(odoo, OdooVersion.v18);
      installBom(odoo, OdooVersion.v18);
    });

    Future<void> chooseFromMenu(WidgetTester tester, String item) async {
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text(item));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('delete asks first, then goes back with a change', (
      tester,
    ) async {
      odoo.on('mrp.bom.unlink', (_) => true);
      final result = await openDetail(tester);
      await settle(tester);

      await chooseFromMenu(tester, 'Delete');
      expect(find.text('Delete Bill of Materials?'), findsOneWidget);
      expect(odoo.callsTo('mrp.bom.unlink'), isEmpty);

      await tester.tap(find.text('Delete').last);
      await settle(tester);

      expect(odoo.argsOf('mrp.bom.unlink'), [
        [7],
      ]);
      // The list behind it is told to refresh.
      expect(result.value, true);
    });

    testWidgets('cancelling the delete changes nothing', (tester) async {
      await openDetail(tester);
      await settle(tester);

      await chooseFromMenu(tester, 'Delete');
      await tester.tap(find.text('Cancel'));
      await settle(tester);

      expect(odoo.callsTo('mrp.bom.unlink'), isEmpty);
      expect(find.text('Table'), findsOneWidget);
    });

    // Odoo refuses to delete a BoM running manufacturing orders use; the
    // person must see Odoo's own explanation, and stay on the screen.
    testWidgets('a refused delete shows the server\'s reason', (tester) async {
      odoo.on(
        'mrp.bom.unlink',
        (_) => throw OdooException({
          'code': 200,
          'message': 'Odoo Server Error',
          'data': {
            'name': 'odoo.exceptions.UserError',
            'message':
                'You can not delete a Bill of Material with running '
                'manufacturing orders.',
          },
        }),
      );
      final result = await openDetail(tester);
      await settle(tester);

      await chooseFromMenu(tester, 'Delete');
      await tester.tap(find.text('Delete').last);
      await settle(tester);

      expect(
        find.textContaining('running manufacturing orders'),
        findsOneWidget,
      );
      expect(find.text('Table'), findsOneWidget);
      expect(result.value, 'not popped');
    });

    testWidgets('archive asks first and reloads', (tester) async {
      odoo.on('mrp.bom.action_archive', (_) => true);
      await openDetail(tester);
      await settle(tester);

      await chooseFromMenu(tester, 'Archive');
      expect(find.text('Archive Bill of Materials?'), findsOneWidget);

      await tester.tap(find.text('Archive').last);
      await settle(tester);

      expect(odoo.argsOf('mrp.bom.action_archive'), [
        [7],
      ]);
    });

    testWidgets('an archived BoM offers Unarchive, with no question', (
      tester,
    ) async {
      installBom(odoo, OdooVersion.v18, active: false);
      odoo.on('mrp.bom.action_unarchive', (_) => true);
      await openDetail(tester);
      await settle(tester);

      await chooseFromMenu(tester, 'Unarchive');
      await settle(tester);

      expect(odoo.argsOf('mrp.bom.action_unarchive'), [
        [7],
      ]);
    });

    testWidgets('duplicate opens the copy', (tester) async {
      odoo.on('mrp.bom.copy', (_) => 50);
      await openDetail(tester);
      await settle(tester);

      await chooseFromMenu(tester, 'Duplicate');
      await settle(tester);

      expect(odoo.argsOf('mrp.bom.copy'), [
        [7],
      ]);
      // The copy was read, as a second screen.
      final reads = odoo.callsTo('mrp.bom.search_read');
      expect(reads.length, greaterThanOrEqualTo(2));
      expect(reads.last['args'], [
        [
          ['id', '=', 50],
          [
            'active',
            'in',
            [true, false],
          ],
        ],
      ]);
    });

    testWidgets('going back reports whether anything changed', (tester) async {
      final result = await openDetail(tester);
      await settle(tester);

      await tester.tap(find.byIcon(HugeIcons.strokeRoundedArrowLeft01));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(result.value, false);
    });
  });
}
