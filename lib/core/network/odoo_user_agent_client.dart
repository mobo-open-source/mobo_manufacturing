import 'package:http/http.dart' as http;

import 'device_user_agent.dart';

/// An [http.Client] for requests to the user's Odoo server: it adds
/// [DeviceUserAgent.value] as `User-Agent`, so Odoo's Devices list names this
/// phone ("Android Mozilla", "Iphone Mozilla") instead of "Unknown Unknown",
/// and lists it once rather than once per client.
///
/// Pass it as `httpClient:` to every `OdooClient`; without one, odoo_rpc uses
/// a bare `http.Client()` that sends Dart's default `Dart/3.x (dart:io)`.
/// Everything else is left to [inner] (a plain `http.Client()` by default,
/// so certificate handling and test zones behave exactly as before).
/// A request that already names its own `User-Agent` keeps it.
class OdooUserAgentClient extends http.BaseClient {
  OdooUserAgentClient([http.Client? inner]) : _inner = inner ?? http.Client();

  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.headers.putIfAbsent('User-Agent', () => DeviceUserAgent.value);
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}

/// Runs [body] with a fresh [OdooUserAgentClient] and closes it afterwards,
/// for helpers that take an optional `client:` and would otherwise open a
/// bare `http.Client()` of their own (`OdooServerDatabase`).
Future<T> withOdooUserAgentClient<T>(
  Future<T> Function(OdooUserAgentClient client) body,
) async {
  final client = OdooUserAgentClient();
  try {
    return await body(client);
  } finally {
    client.close();
  }
}
