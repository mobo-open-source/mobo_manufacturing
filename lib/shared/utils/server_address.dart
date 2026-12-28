/// A server address split into the scheme and the rest (`host[:port][/path]`).
///
/// The server-entry screens show the scheme in a dropdown next to the address
/// field, so the field itself should hold only the host. People still paste or
/// pick full URLs, though, and the scheme in the text and the one in the
/// dropdown used to disagree — the app then quietly connected with one of them.
/// Parsing in one place keeps the rule the same everywhere: a scheme that is
/// *written out* beats the dropdown, and everything else follows the dropdown.
class ServerAddress {
  const ServerAddress({
    required this.protocol,
    required this.host,
    required this.hasScheme,
  });

  static const String http = 'http://';
  static const String https = 'https://';

  /// `http://` or `https://`.
  final String protocol;

  /// Host with port and path if any, without scheme or trailing slash.
  final String host;

  /// Whether the parsed text carried an explicit `http://` / `https://`.
  final bool hasScheme;

  /// The full base URL, or `''` while nothing has been typed.
  String get url => host.isEmpty ? '' : '$protocol$host';

  static final RegExp _scheme = RegExp(r'^(https?)://', caseSensitive: false);

  /// Splits [input]; [fallbackProtocol] is used when no scheme is written out.
  ///
  /// Surrounding whitespace and trailing slashes are dropped — a stored
  /// `https://host/` would otherwise produce `https://host//web/...` — but the
  /// host is left as typed, since callers are editing it.
  factory ServerAddress.parse(String input, {String fallbackProtocol = https}) {
    var text = input.trim();
    var protocol = normalizeProtocol(fallbackProtocol);

    final match = _scheme.firstMatch(text);
    if (match != null) {
      protocol = '${match.group(1)!.toLowerCase()}://';
      text = text.substring(match.end);
    }

    text = text.replaceAll(RegExp(r'/+$'), '').trim();
    return ServerAddress(
      protocol: protocol,
      host: text,
      hasScheme: match != null,
    );
  }

  /// Reduces any spelling of a scheme (`https`, `HTTPS://`, ...) to
  /// `http://` or `https://`; anything unrecognised is `https://`.
  ///
  /// History written by different screens spelled the scheme differently, and
  /// `'$protocol$host'` turned a bare `https` into the host `httpshost`.
  static String normalizeProtocol(String? value) {
    final v = (value ?? '').trim().toLowerCase();
    if (v == 'http' || v.startsWith('http://')) return http;
    return https;
  }

  /// The scheme at the start of [input] (`http://` / `https://`), or null.
  static String? schemeOf(String input) {
    final match = _scheme.firstMatch(input.trimLeft());
    return match == null ? null : '${match.group(1)!.toLowerCase()}://';
  }

  /// A host name label: letters, digits, `_` and `-`, not starting or ending
  /// with `-`. Unicode letters are allowed (internationalised names), and `_`
  /// because internal DNS and Docker names use it.
  static final RegExp _label = RegExp(
    r'^[\p{L}\p{N}_]([\p{L}\p{N}_-]*[\p{L}\p{N}_])?$',
    unicode: true,
  );

  /// Splits `host[:port][/path]` into host and port, or null when it is not
  /// that shape (an empty host, a `:` with no port after it, a port that is not
  /// a number from 1 to 65535).
  static ({String host, String? port})? _split(String address) {
    var text = address.trim();
    final cut = text.indexOf(RegExp(r'[/?#]'));
    if (cut >= 0) text = text.substring(0, cut);
    if (text.isEmpty) return null;

    String host;
    String? port;
    if (text.startsWith('[')) {
      // A bracketed IPv6 address, with an optional port after the bracket.
      final end = text.indexOf(']');
      if (end < 0) return null;
      host = text.substring(0, end + 1);
      final rest = text.substring(end + 1);
      if (rest.isNotEmpty) {
        if (!rest.startsWith(':')) return null;
        port = rest.substring(1);
      }
    } else {
      final colon = text.indexOf(':');
      host = colon < 0 ? text : text.substring(0, colon);
      port = colon < 0 ? null : text.substring(colon + 1);
    }

    if (port != null) {
      final number = int.tryParse(port);
      if (!RegExp(r'^\d{1,5}$').hasMatch(port) ||
          number == null ||
          number < 1 ||
          number > 65535) {
        return null;
      }
    }
    return (host: host, port: port);
  }

  /// Whether [address] (`host[:port][/path]`, no scheme) is a well-formed
  /// server address — one worth sending to the network.
  ///
  /// A bare host name such as `odoo` counts: single-label names are normal on
  /// an intranet. What does not count is something plainly unfinished or
  /// invalid: `odoo.`, `host:`, `a b`, `.com`. The server screens use this to
  /// answer such text with a message instead of a request.
  static bool isWellFormedHost(String address) {
    final parts = _split(address);
    if (parts == null) return false;

    if (parts.host.startsWith('[')) {
      return RegExp(r'^\[[0-9a-fA-F:.]+\]$').hasMatch(parts.host);
    }
    return parts.host.split('.').every(_label.hasMatch);
  }

  @override
  String toString() => url;
}
