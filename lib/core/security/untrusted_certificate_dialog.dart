import 'package:flutter/material.dart';

import '../navigation/global_keys.dart';
import 'server_trust.dart';

/// Asks whether to trust [certificate]. Registered as
/// [ServerTrust.onUntrusted]; refuses when there is no screen to ask on, and
/// when the dialog is dismissed.
Future<bool> askToTrustCertificate(UntrustedCertificate certificate) async {
  final context = navigatorKey.currentContext;
  if (context == null || !context.mounted) return false;
  return await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => UntrustedCertificateDialog(certificate: certificate),
      ) ??
      false;
}

/// Shows an untrusted certificate with what is needed to check it.
class UntrustedCertificateDialog extends StatelessWidget {
  const UntrustedCertificateDialog({super.key, required this.certificate});

  final UntrustedCertificate certificate;

  @override
  Widget build(BuildContext context) {
    final expires = certificate.validUntil;
    return AlertDialog(
      scrollable: true,
      icon: const Icon(Icons.gpp_maybe_outlined, color: Colors.red),
      title: Text(
        certificate.isReplacement
            ? 'Server certificate changed'
            : 'Certificate not trusted',
      ),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            certificate.isReplacement
                ? '${certificate.server} now uses a different certificate from '
                      'the one you approved. Someone may be intercepting the '
                      'connection.'
                : 'The identity of ${certificate.server} could not be '
                      'confirmed. Someone may be intercepting the connection '
                      'to read your password.',
          ),
          const SizedBox(height: 12),
          const Text(
            'Only continue if your administrator confirms this fingerprint:',
          ),
          const SizedBox(height: 8),
          SelectableText(
            certificate.fingerprint,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          ),
          const SizedBox(height: 12),
          if (certificate.issuer.isNotEmpty)
            Text('Issued by: ${certificate.issuer}'),
          if (expires != null)
            Text(
              'Valid until: ${expires.toLocal().toString().split(' ').first}',
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Trust this certificate'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
