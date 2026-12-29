import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../../core/company/services/connectivity_service.dart';
import '../../core/company/session/company_session_manager.dart';
import '../../core/network/io_client.dart';
import '../../shared/utils/odoo_error.dart';
import 'bom_service.dart' show BomException;

/// What the server answered to a download.
class BomHttpResponse {
  final int status;
  final Uint8List bytes;

  const BomHttpResponse(this.status, this.bytes);
}

/// Sends one GET and returns what came back — the seam tests replace.
typedef BomHttpGet =
    Future<BomHttpResponse> Function(Uri url, Map<String, String> headers);

/// Who the download is made as: the server and the signed-in session.
class BomReportSession {
  final String baseUrl;
  final String sessionId;

  /// The companies the session may read, the selected one first — what Odoo's
  /// own web client sends as the `cids` cookie.
  final List<int> companyIds;

  const BomReportSession({
    required this.baseUrl,
    required this.sessionId,
    this.companyIds = const [],
  });
}

/// Downloads a bill of materials' **BoM Overview** — Odoo's own report
/// (`mrp.report_bom_structure`): the structure with its components,
/// operations, costs, availability and lead times — as a PDF.
///
/// The report is not drawn here. Odoo renders it, so the file is the one its
/// own *BoM Overview → Print* gives, with the same costs, on every version:
/// the report and its `/report/pdf/…` route are the same on 17, 18, 19 and 20,
/// and with no options given Odoo shows every column and unfolds every level,
/// at the bill of materials' own quantity.
class BomOverviewService {
  /// The `report_name` of the BoM Overview in every supported version.
  static const String reportName = 'mrp.report_bom_structure';

  /// Rendering a large structure can take a while on the server.
  static const Duration defaultTimeout = Duration(seconds: 90);

  final BomHttpGet _get;
  final Future<BomReportSession?> Function() _session;
  final Future<void> Function() _ensureOnline;
  final Duration _timeout;

  BomOverviewService({
    BomHttpGet? get,
    Future<BomReportSession?> Function()? session,
    Future<void> Function()? ensureOnline,
    Duration? timeout,
  }) : _get = get ?? _httpGet,
       _session = session ?? _currentSession,
       _ensureOnline = ensureOnline ?? _requireNetwork,
       _timeout = timeout ?? defaultTimeout;

  /// The address of the report for [bomId] on [baseUrl].
  ///
  /// With [companyIds], the selected one first, it carries the `context` Odoo's
  /// own web client sends when it prints a report (`allowed_company_ids`), which
  /// is what the report reads its company, currency and records by. Without it
  /// the server falls back to the user's default company and the report may be
  /// drawn for another one than the list the bill of materials was opened from.
  static Uri urlFor(
    String baseUrl,
    int bomId, {
    List<int> companyIds = const [],
  }) {
    final origin = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final url = Uri.parse('$origin/report/pdf/$reportName/$bomId');
    if (companyIds.isEmpty) return url;
    return url.replace(
      queryParameters: {
        'context': jsonEncode({'allowed_company_ids': companyIds}),
      },
    );
  }

  /// A file name for the saved report: `BoM_Overview_Acoustic_Bloc_Screens.pdf`.
  static String fileNameFor(String productName) {
    final slug = productName
        .trim()
        .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    return slug.isEmpty ? 'BoM_Overview.pdf' : 'BoM_Overview_$slug.pdf';
  }

  /// Downloads the overview of [bomId] as PDF bytes.
  ///
  /// Throws [BomException] with a message fit for the screen when the server
  /// answers with something that is not a PDF.
  Future<Uint8List> download(int bomId) async {
    await _ensureOnline();

    final session = await _session();
    if (session == null) {
      throw const BomException(
        'Your session has expired. Please log in again.',
      );
    }

    final BomHttpResponse response;
    try {
      response = await _get(
        urlFor(session.baseUrl, bomId, companyIds: session.companyIds),
        {'Cookie': _cookie(session), 'Accept': 'application/pdf'},
      ).timeout(_timeout);
    } on TimeoutException {
      throw const BomException(
        'The server took too long to create the overview. Please try again.',
      );
    }

    if (response.status == 200 && isPdf(response.bytes)) return response.bytes;
    throw BomException(_whyNotPdf(response));
  }

  /// The cookies Odoo reads to know who is asking and for which companies.
  static String _cookie(BomReportSession session) => [
    'session_id=${session.sessionId}',
    if (session.companyIds.isNotEmpty) 'cids=${session.companyIds.join('-')}',
  ].join('; ');

  /// Whether [bytes] start like a PDF (`%PDF-`).
  static bool isPdf(Uint8List bytes) =>
      bytes.length > 5 &&
      bytes[0] == 0x25 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x44 &&
      bytes[3] == 0x46 &&
      bytes[4] == 0x2D;

  /// What to tell the user when the answer is not a PDF.
  ///
  /// Odoo reports a failure of the report route as its usual error payload,
  /// HTML-escaped (`{&quot;message&quot;: …}`), most often because the server
  /// has no `wkhtmltopdf` to make PDFs with. An answer that is a web page is
  /// the login page: the session is no longer valid.
  static String _whyNotPdf(BomHttpResponse response) {
    final text = utf8.decode(response.bytes, allowMalformed: true).trim();

    if (response.status == 401 || response.status == 403) {
      return 'Your session has expired. Please log in again.';
    }

    final message = _odooMessage(text);
    if (message != null) return message;

    final isPage = text.toLowerCase().contains('<html');
    if (response.status == 200 && isPage) {
      return 'The server did not send a PDF. Please log in again, or check '
          'that PDF printing is set up on the server.';
    }
    if (response.status == 404) {
      return 'This server has no BoM Overview report.';
    }
    return 'The server could not create the overview. Please try again.';
  }

  /// The message inside an Odoo error payload, or null when [text] is not one.
  static String? _odooMessage(String text) {
    if (!text.startsWith('{') && !text.startsWith('{&')) return null;

    final unescaped = text
        .replaceAll('&quot;', '"')
        .replaceAll('&#34;', '"')
        .replaceAll('&#x27;', "'")
        .replaceAll('&#39;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&amp;', '&');

    try {
      final payload = jsonDecode(unescaped);
      if (payload is Map) {
        final readable = odooErrorMessage(payload, fallback: '');
        if (readable.isNotEmpty) return readable;
      }
    } catch (_) {
      // Not JSON after all: fall through to the generic reading below.
    }
    final readable = readableErrorText(unescaped, fallback: '');
    return readable.isEmpty ? null : readable;
  }

  static Future<BomHttpResponse> _httpGet(
    Uri url,
    Map<String, String> headers,
  ) async {
    final response = await ioClient.get(url, headers: headers);
    return BomHttpResponse(response.statusCode, response.bodyBytes);
  }

  static Future<BomReportSession?> _currentSession() async {
    final client = await CompanySessionManager.getClientEnsured();
    final session = await CompanySessionManager.getCurrentSession();

    final sessionId = client.sessionId?.id ?? session?.sessionId ?? '';
    if (sessionId.isEmpty) return null;

    final selected = session?.companyId;
    return BomReportSession(
      baseUrl: client.baseURL,
      sessionId: sessionId,
      companyIds: [
        ?selected,
        for (final id in session?.allowedCompanyIds ?? const <int>[])
          if (id != selected) id,
      ],
    );
  }

  static Future<void> _requireNetwork() async {
    bool online;
    try {
      online = await ConnectivityService.instance.isNetworkAvailable();
    } catch (_) {
      // No connectivity plugin (a desktop build, a test): let the request
      // decide instead of refusing to try.
      return;
    }
    if (!online) {
      throw NoInternetException(
        'No internet connection. Please check your network and try again.',
      );
    }
  }
}
