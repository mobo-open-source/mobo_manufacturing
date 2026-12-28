import 'odoo_user_agent_client.dart';

/// Shared client for requests to the Odoo server.
///
/// Sends the device `User-Agent` ([OdooUserAgentClient]). Self-signed servers
/// work once the user has approved their certificate (`ServerTrust`).
final ioClient = OdooUserAgentClient();
