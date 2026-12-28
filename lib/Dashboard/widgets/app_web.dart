import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../shared/widgets/skeleton.dart';
import '../../shared/widgets/snackbar.dart';
import '../../shared/utils/odoo_error.dart';
import '../../shared/widgets/safe_scaffold.dart';

/// Displays a web page inside the app using WebView.
///
/// Features:
/// • Loads external URLs inside app
/// • Shows a page-shaped shimmer while the page loads
/// • Handles web errors with snackbar feedback
/// • Supports optional page title
class InAppWebPage extends StatefulWidget {
  final Uri url;
  final String? title;

  const InAppWebPage({super.key, required this.url, this.title});

  @override
  State<InAppWebPage> createState() => _InAppWebPageState();
}

class _InAppWebPageState extends State<InAppWebPage> {
  bool isLoading = true;
  late final WebViewController _controller;

  @override
  void initState() {
    super.initState();

    /// Initializes WebView controller and loads the requested URL.
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..loadRequest(widget.url)
      ..setNavigationDelegate(
        NavigationDelegate(
          /// Triggered when page finishes loading.
          onPageFinished: (_) {
            if (mounted) setState(() => isLoading = false);
          },

          /// Triggered when web resource fails to load.
          onWebResourceError: (error) {
            if (mounted) {
              CustomSnackbar.showError(
                context,
                webPageErrorMessage(error.description),
              );
            }
          },
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return SafeScaffold(
      appBar: AppBar(
        title: Text(
          widget.title ?? 'Web Page',
          style: TextStyle(
            fontWeight: FontWeight.w600,
            letterSpacing: 0.5,
            color: isDark ? Colors.white : Colors.black,
          ),
        ),

        /// Custom back button.
        leading: IconButton(
          icon: Icon(
            HugeIcons.strokeRoundedArrowLeft01,
            color: isDark ? Colors.white : Colors.black,
            size: 28,
          ),
          onPressed: () => Navigator.of(context).pop(),
        ),
        automaticallyImplyLeading: false,
      ),
      body: Stack(
        children: [
          /// Main WebView content.
          WebViewWidget(controller: _controller),

          /// Shimmer over the (still blank) web view while the page loads.
          if (isLoading)
            Positioned.fill(
              child: ColoredBox(
                color: Theme.of(context).scaffoldBackgroundColor,
                child: const _WebPageSkeleton(),
              ),
            ),
        ],
      ),
    );
  }
}

/// A page-shaped placeholder: a heading and a few paragraphs of text lines.
class _WebPageSkeleton extends StatelessWidget {
  const _WebPageSkeleton();

  /// Line lengths of one paragraph, the last one short as a paragraph ends.
  static const _paragraph = [1.0, 0.96, 0.92, 1.0, 0.55];

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
      child: SkeletonShimmer(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SkeletonBar(widthFactor: 0.55, height: 24),
            const SizedBox(height: 28),
            for (var p = 0; p < 4; p++) ...[
              for (final length in _paragraph) ...[
                SkeletonBar(widthFactor: length, height: 12),
                const SizedBox(height: 12),
              ],
              const SizedBox(height: 20),
            ],
          ],
        ),
      ),
    );
  }
}
