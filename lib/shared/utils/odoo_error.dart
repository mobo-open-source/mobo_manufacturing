import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' show ClientException;
import 'package:odoo_rpc/odoo_rpc.dart';

import '../../core/company/services/connectivity_service.dart';

/// Turns a raw RPC failure into a short message that is safe to show to a user.
///
/// `OdooException.error` carries the JSON-RPC error payload, which for a server
/// side `UserError` / `ValidationError` / `AccessError` looks like:
///
/// ```json
/// {
///   "code": 200,
///   "message": "Odoo Server Error",
///   "data": {
///     "name": "odoo.exceptions.UserError",
///     "message": "You can only enter positive quantities.",
///     "debug": "Traceback (most recent call last): ...",
///     "arguments": ["You can only enter positive quantities."]
///   }
/// }
/// ```
///
/// So `data.message` is exactly the text Odoo would have shown in its own UI —
/// that is what we surface, instead of a generic "something went wrong".
/// Falls back to [fallback] only when nothing usable can be extracted.
String odooErrorMessage(Object? error, {required String fallback}) {
  if (error == null) return fallback;

  if (error is OdooSessionExpiredException) {
    return 'Your session has expired. Please log in again.';
  }
  if (error is NoInternetException) {
    return 'No internet connection. Please check your network and try again.';
  }
  if (error is ServerUnreachableException) {
    return 'Server is unreachable. Please try again later.';
  }
  if (error is TimeoutException) {
    return 'The server took too long to answer. Please try again.';
  }
  // A [ClientException] is http's own word for a dropped connection, and its
  // text ends in the address that was called.
  if (error is SocketException ||
      error is HandshakeException ||
      error is ClientException) {
    return 'Could not reach the server. Please check your connection and try '
        'again.';
  }
  if (error is FormatException) {
    return 'The server sent a response the app could not read. Please try '
        'again.';
  }
  // An answer that was not shaped as expected: Dart's text for it ("type
  // 'Null' is not a subtype of…") is about the code, not for the user.
  if (error is TypeError || error is NoSuchMethodError || error is RangeError) {
    return fallback;
  }

  final extracted = _usable(
    _fromPayload(error is OdooException ? error.error : error) ??
        _fromText(error.toString()),
  );
  return extracted ?? fallback;
}

/// A web view's error description (`net::ERR_NAME_NOT_RESOLVED` on Android,
/// "The Internet connection appears to be offline." on iOS, …) as a sentence a
/// person can act on.
String webPageErrorMessage(String? description) {
  final text = (description ?? '').toLowerCase();

  if (text.contains('internet_disconnected') ||
      text.contains('offline') ||
      text.contains('network_changed')) {
    return 'No internet connection. Please check your network and try again.';
  }
  if (text.contains('timed_out') || text.contains('timed out')) {
    return 'The page took too long to load. Please try again.';
  }
  if (text.contains('cert') ||
      text.contains('ssl') ||
      text.contains('secure')) {
    return 'The secure connection to the page could not be verified.';
  }
  if (text.contains('name_not_resolved') ||
      text.contains('unreachable') ||
      text.contains('refused') ||
      text.contains('connection_') ||
      text.contains('hostname')) {
    return 'Could not reach the page. Please check your connection and try '
        'again.';
  }
  return 'The page could not be loaded. Please try again.';
}

/// Turns a message that may have a raw exception dump in it into one that is
/// safe to show a user, for text that was built by hand from an error
/// (`'Failed to load data: $e'`) rather than from the error itself.
///
/// What it does with [message]:
/// * a message that is already plain text is returned as it is;
/// * a raw dump in it — an `OdooException: {code: 200, …}` payload, a Python
///   traceback, a `{…}` map — is replaced by the text Odoo would have shown,
///   keeping whatever the caller wrote in front (`Failed to load data:`);
/// * when no readable text can be got out of it, or what is left is only
///   punctuation (`}]`), [fallback] — or the part the caller wrote, when there
///   is one — is shown instead.
///
/// This is the last line of defence, so nothing user-facing ever reads as a
/// stack trace or a stray bracket.
String readableErrorText(
  String? message, {
  String fallback = 'Something went wrong. Please try again.',
}) {
  final text = message?.trim() ?? '';
  if (text.isEmpty) return fallback;

  final dump = _rawDump.firstMatch(text);
  if (dump == null) {
    return _usable(_dropExceptionPrefix(text)) ?? fallback;
  }

  final prefix = text.substring(0, dump.start).trim();
  final extracted = _usable(_fromText(text.substring(dump.start)));
  if (extracted != null) {
    return prefix.isEmpty ? extracted : '$prefix $extracted';
  }

  // Nothing readable in the dump: keep what the caller said, ended properly.
  final lead = prefix.replaceFirst(RegExp(r'[:\-–\s]+$'), '');
  if (_usable(lead) == null) return fallback;
  return '$lead. Please try again.';
}

/// Where a raw exception dump begins inside a longer message.
final RegExp _rawDump = RegExp(
  r'[A-Za-z_][\w.]*(?:Exception|Error)\s*:\s*[\{\[]'
  r'|\{\s*"?code"?\s*:'
  r'|Traceback \(most recent call last\)'
  r'|OdooException|OdooSessionExpiredException',
);

/// `Exception: text` / `Bad state: text` → `text`.
String _dropExceptionPrefix(String text) => text.replaceFirst(
  RegExp(r'^(?:(?:[A-Za-z_][\w.]*)?(?:Exception|Error)|Bad state)\s*:\s*'),
  '',
);

/// [text] if it is something a person can read, else null.
///
/// Rejects what an extraction leaves behind when it goes wrong: nothing at
/// all, only punctuation (`}]`), a structure that was never unpacked
/// (`{code: 200, …}`), or a traceback.
String? _usable(String? text) {
  final value = text?.trim() ?? '';
  if (value.isEmpty) return null;
  if (!RegExp(r'\p{L}{2,}', unicode: true).hasMatch(value)) return null;
  if (value.startsWith('{') || value.startsWith('[')) return null;
  if (value.contains('Traceback (most recent call last)')) return null;
  if (RegExp(r'File "[^"]+", line \d+').hasMatch(value)) return null;
  return value;
}

/// Reads the user-facing text out of the JSON-RPC error payload.
String? _fromPayload(Object? raw) {
  if (raw is! Map) return null;

  final data = raw['data'];
  if (data is Map) {
    final message = data['message'];
    if (message is String && message.trim().isNotEmpty) {
      return _clean(message);
    }
    // Some exceptions only fill `arguments` (e.g. raised without a message).
    final arguments = data['arguments'];
    if (arguments is List) {
      for (final argument in arguments) {
        if (argument is String && argument.trim().isNotEmpty) {
          return _clean(argument);
        }
      }
    }
  }

  final message = raw['message'];
  if (message is String &&
      message.trim().isNotEmpty &&
      message.trim() != 'Odoo Server Error') {
    return _clean(message);
  }
  return null;
}

/// Last-resort parsing for payloads that reach us already stringified.
String? _fromText(String text) {
  // A Python traceback ends with the exception itself: `odoo.exceptions.
  // UserError: <the message>`. Everything above it is stack frames.
  if (text.contains('Traceback (most recent call last)')) {
    final lines = text
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty);
    for (final line in lines.toList().reversed) {
      final tail = RegExp(
        r'^[A-Za-z_][\w.]*(?:Error|Exception|Warning)\s*:\s*(.+)$',
      ).firstMatch(line);
      if (tail != null) return _clean(tail.group(1)!);
    }
    return null;
  }

  // A stringified payload has several `message:` fields — the generic "Odoo
  // Server Error" of the envelope first, then the one in `data` that is the
  // actual text — so the first usable one is taken, not just the first.
  final matches = RegExp(
    r'message:\s*([\s\S]*?)(?=,\s*(?:arguments|context|data|debug|name|code):|\}\s*$)',
    caseSensitive: false,
  ).allMatches(text);
  for (final match in matches) {
    final candidate = _clean(match.group(1)!);
    if (candidate.isNotEmpty && candidate != 'Odoo Server Error') {
      return candidate;
    }
  }

  // Drop the exception class prefix so we never show "OdooException: {code: ...".
  final withoutPrefix = text.replaceFirst(RegExp(r'^\w*Exception:\s*'), '');
  if (withoutPrefix.startsWith('{')) return null;
  return _clean(withoutPrefix);
}

/// Strips the markup and escapes Odoo may embed in a message, and nothing
/// else: the words are Odoo's, as they were written.
String _clean(String message) {
  var cleaned = message
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]+>'), '')
      .replaceAll(r'\n', '\n')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'");

  final lines = cleaned
      .split('\n')
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .toList();
  // Lines of nothing but punctuation (`}]`, `[{`) are what is left of a
  // structure around the sentence, not part of it.
  final readable = lines
      .where((line) => RegExp(r'\p{L}', unicode: true).hasMatch(line))
      .toList();
  cleaned = (readable.isEmpty ? lines : readable).join('\n').trim();

  if (cleaned.length > 1500) {
    cleaned = '${cleaned.substring(0, 1500).trimRight()}…';
  }
  return cleaned;
}
