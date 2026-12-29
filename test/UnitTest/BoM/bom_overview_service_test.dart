import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/BoM/service/bom_overview_service.dart';
import 'package:mobo_manufacturing_app/BoM/service/bom_service.dart';
import 'package:mobo_manufacturing_app/core/company/services/connectivity_service.dart';
import 'package:mobo_manufacturing_app/shared/utils/odoo_error.dart';

/// Downloading a bill of materials' BoM Overview: Odoo's own report as a PDF.
void main() {
  Uint8List pdf() => Uint8List.fromList(utf8.encode('%PDF-1.7\n1 0 obj\n'));

  Uint8List text(String value) => Uint8List.fromList(utf8.encode(value));

  const session = BomReportSession(
    baseUrl: 'https://odoo.example.com',
    sessionId: 'abc123',
    companyIds: [2, 1, 3],
  );

  /// A service whose server answers [response], remembering what it was asked.
  ({BomOverviewService service, List<(Uri, Map<String, String>)> asked}) serve(
    BomHttpResponse response, {
    BomReportSession? as = session,
  }) {
    final asked = <(Uri, Map<String, String>)>[];
    final service = BomOverviewService(
      get: (url, headers) async {
        asked.add((url, headers));
        return response;
      },
      session: () async => as,
      ensureOnline: () async {},
    );
    return (service: service, asked: asked);
  }

  Future<String> failureOf(BomOverviewService service) async {
    try {
      await service.download(7);
    } catch (error) {
      return odooErrorMessage(error, fallback: 'FALLBACK');
    }
    fail('the download should have failed');
  }

  group('the request', () {
    // Odoo's report route is the same on 17, 18, 19 and 20, and with no
    // options it unfolds every level and shows every column.
    test('asks the standard report route, as the signed-in user', () async {
      final server = serve(BomHttpResponse(200, pdf()));

      final bytes = await server.service.download(7);

      expect(bytes, pdf());
      final (url, headers) = server.asked.single;
      expect(
        url.replace(query: '').toString(),
        'https://odoo.example.com/report/pdf/mrp.report_bom_structure/7?',
      );
      // The context Odoo's own Print sends, so the report is made for the
      // companies the list was read for.
      expect(jsonDecode(url.queryParameters['context']!), {
        'allowed_company_ids': [2, 1, 3],
      });
      // Who is asking, and for which companies (the selected one first).
      expect(headers['Cookie'], 'session_id=abc123; cids=2-1-3');
      expect(headers['Accept'], 'application/pdf');
    });

    test('no companies, no context: the address stays plain', () async {
      final server = serve(
        BomHttpResponse(200, pdf()),
        as: const BomReportSession(baseUrl: 'https://x.test', sessionId: 's'),
      );

      await server.service.download(7);

      expect(
        server.asked.single.$1.toString(),
        'https://x.test/report/pdf/mrp.report_bom_structure/7',
      );
    });

    test('sends no company cookie when there are none', () async {
      final server = serve(
        BomHttpResponse(200, pdf()),
        as: const BomReportSession(baseUrl: 'https://x.test', sessionId: 's'),
      );

      await server.service.download(7);

      expect(server.asked.single.$2['Cookie'], 'session_id=s');
    });

    test('a trailing slash on the server address does not double up', () {
      expect(
        BomOverviewService.urlFor('https://odoo.example.com/', 12).toString(),
        'https://odoo.example.com/report/pdf/mrp.report_bom_structure/12',
      );
    });
  });

  group('file name', () {
    test('is the product, safe for any file system', () {
      expect(
        BomOverviewService.fileNameFor('Acoustic Bloc Screens'),
        'BoM_Overview_Acoustic_Bloc_Screens.pdf',
      );
      expect(
        BomOverviewService.fileNameFor('[FURN_0269] Chair / Black (L)'),
        'BoM_Overview_FURN_0269_Chair_Black_L.pdf',
      );
    });

    test('falls back to a plain name', () {
      expect(BomOverviewService.fileNameFor(''), 'BoM_Overview.pdf');
      expect(BomOverviewService.fileNameFor('***'), 'BoM_Overview.pdf');
    });
  });

  group('what counts as a PDF', () {
    test('starts with %PDF-', () {
      expect(BomOverviewService.isPdf(pdf()), isTrue);
      expect(BomOverviewService.isPdf(text('<html>')), isFalse);
      expect(BomOverviewService.isPdf(Uint8List(0)), isFalse);
      expect(BomOverviewService.isPdf(text('%PDF')), isFalse);
    });
  });

  group('when the server does not send a PDF', () {
    test('a login page means the session is no longer valid', () async {
      final server = serve(
        BomHttpResponse(200, text('<html><body>Log in</body></html>')),
      );

      expect(
        await failureOf(server.service),
        'The server did not send a PDF. Please log in again, or check that '
        'PDF printing is set up on the server.',
      );
    });

    test('401 and 403 mean the session expired', () async {
      for (final status in [401, 403]) {
        final server = serve(BomHttpResponse(status, text('')));
        expect(
          await failureOf(server.service),
          'Your session has expired. Please log in again.',
          reason: '$status',
        );
      }
    });

    // Odoo answers a failed report with its error payload, HTML-escaped. The
    // usual cause is a server with no wkhtmltopdf.
    test('Odoo\'s own explanation is shown, not its payload', () async {
      const payload =
          '{&quot;code&quot;: 200, &quot;message&quot;: &quot;Odoo Server '
          'Error&quot;, &quot;data&quot;: {&quot;name&quot;: '
          '&quot;odoo.exceptions.UserError&quot;, &quot;message&quot;: '
          '&quot;Unable to find Wkhtmltopdf on this system. The PDF can not '
          'be created.&quot;}}';
      final server = serve(BomHttpResponse(500, text(payload)));

      final message = await failureOf(server.service);

      expect(message, contains('Unable to find Wkhtmltopdf'));
      expect(message, isNot(contains('&quot;')));
      expect(message, isNot(contains('{')));
    });

    test('an access error reads as Odoo wrote it', () async {
      const payload =
          '{"code": 200, "message": "Odoo Server Error", "data": '
          '{"name": "odoo.exceptions.AccessError", "message": "You are not '
          'allowed to access Bill of Material records."}}';
      final server = serve(BomHttpResponse(500, text(payload)));

      expect(
        await failureOf(server.service),
        'You are not allowed to access Bill of Material records.',
      );
    });

    test('a server without the report says so', () async {
      final server = serve(BomHttpResponse(404, text('Not Found')));

      expect(
        await failureOf(server.service),
        'This server has no BoM Overview report.',
      );
    });

    test('anything else is a plain sentence, never raw output', () async {
      for (final response in [
        BomHttpResponse(500, text('Traceback (most recent call last): boom')),
        BomHttpResponse(200, Uint8List(0)),
        BomHttpResponse(502, text('Bad Gateway')),
      ]) {
        final message = await failureOf(serve(response).service);
        expect(
          message,
          'The server could not create the overview. Please try again.',
        );
      }
    });

    test('an empty answer with a 200 is not a PDF either', () async {
      final server = serve(BomHttpResponse(200, Uint8List(0)));

      await expectLater(
        server.service.download(7),
        throwsA(isA<BomException>()),
      );
    });
  });

  group('session, network and time', () {
    test('without a session the user is told to log in', () async {
      final server = serve(BomHttpResponse(200, pdf()), as: null);

      expect(
        await failureOf(server.service),
        'Your session has expired. Please log in again.',
      );
      expect(server.asked, isEmpty);
    });

    test('offline fails at once, before asking the server', () async {
      final asked = <Uri>[];
      final service = BomOverviewService(
        get: (url, headers) async {
          asked.add(url);
          return BomHttpResponse(200, pdf());
        },
        session: () async => session,
        ensureOnline: () async => throw NoInternetException('x'),
      );

      expect(
        await failureOf(service),
        'No internet connection. Please check your network and try again.',
      );
      expect(asked, isEmpty);
    });

    // Rendering a big structure is slow, but a server that never answers must
    // not leave a spinner up for ever.
    test('a server that never answers is given up on', () async {
      final service = BomOverviewService(
        get: (url, headers) => Completer<BomHttpResponse>().future,
        session: () async => session,
        ensureOnline: () async {},
        timeout: const Duration(milliseconds: 50),
      );

      expect(
        await failureOf(service),
        'The server took too long to create the overview. Please try again.',
      );
    });

    test('a connection that drops is reported in words', () async {
      final service = BomOverviewService(
        get: (url, headers) async => throw const FormatException('x'),
        session: () async => session,
        ensureOnline: () async {},
      );

      final message = await failureOf(service);

      expect(message, isNot(contains('FormatException')));
      expect(message, isNotEmpty);
    });
  });
}
