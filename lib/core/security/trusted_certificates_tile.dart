import 'package:flutter/material.dart';

import 'server_trust.dart';

/// Settings entry listing the servers whose certificate the user approved,
/// so an approval can be withdrawn. Hidden while there are none.
class TrustedCertificatesTile extends StatefulWidget {
  const TrustedCertificatesTile({super.key});

  @override
  State<TrustedCertificatesTile> createState() =>
      _TrustedCertificatesTileState();
}

class _TrustedCertificatesTileState extends State<TrustedCertificatesTile> {
  Future<void> _open() async {
    await showDialog<void>(
      context: context,
      builder: (_) => const _TrustedCertificatesDialog(),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (ServerTrust.approved.isEmpty) return const SizedBox.shrink();
    return ListTile(
      leading: const Icon(Icons.verified_user_outlined),
      title: const Text('Trusted certificates'),
      subtitle: const Text('Servers whose certificate you approved'),
      onTap: _open,
    );
  }
}

class _TrustedCertificatesDialog extends StatefulWidget {
  const _TrustedCertificatesDialog();

  @override
  State<_TrustedCertificatesDialog> createState() =>
      _TrustedCertificatesDialogState();
}

class _TrustedCertificatesDialogState
    extends State<_TrustedCertificatesDialog> {
  Future<void> _forget(String server) async {
    await ServerTrust.forget(server);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final servers = ServerTrust.approved.keys.toList()..sort();
    return AlertDialog(
      scrollable: true,
      title: const Text('Trusted certificates'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (servers.isEmpty) const Text('None.'),
          for (final server in servers)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(server),
              trailing: IconButton(
                tooltip: 'Stop trusting',
                icon: const Icon(Icons.delete_outline),
                onPressed: () => _forget(server),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
