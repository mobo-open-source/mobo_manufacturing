import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../globals.dart';
import '../../shared/widgets/skeleton.dart';

/// The greeting at the top of the dashboard, as the Rental app draws it: a card
/// in the brand colour with "Good Morning Name!", a line under it, and the
/// user's picture on the right.
///
/// While the user's details are on their way ([isLoading]) the whole card is one
/// solid block of its size, shimmering in the colours every placeholder in the
/// app shares, so nothing moves when they arrive.
class DashboardGreetingCard extends StatelessWidget {
  final String? userName;
  final ImageProvider? userAvatar;
  final Widget? userAvatarWidget;
  final bool isLoading;
  final bool isOffline;

  /// The clock, replaceable in tests.
  final DateTime Function()? clock;

  const DashboardGreetingCard({
    super.key,
    this.userName,
    this.userAvatar,
    this.userAvatarWidget,
    this.isLoading = false,
    this.isOffline = false,
    this.clock,
  });

  /// What the app calls a user whose name it does not know yet (and what Odoo
  /// answers for an empty field): not a name to greet.
  static const _placeholderNames = {'user', 'unknown', 'false', 'null'};

  /// The first word of [fullName], or null when there is no real name.
  static String? firstNameOf(String? fullName) {
    final name = fullName?.trim() ?? '';
    if (name.isEmpty || _placeholderNames.contains(name.toLowerCase())) {
      return null;
    }
    return name.split(RegExp(r'\s+')).first;
  }

  String _getGreeting() {
    final hour = (clock ?? DateTime.now)().hour;
    if (hour < 12) {
      return 'Good Morning';
    } else if (hour < 17) {
      return 'Good Afternoon';
    } else {
      return 'Good Evening';
    }
  }

  /// `Good Morning Ana!`, or `Good Morning!` when there is no name.
  String buildGreetingText() {
    final firstName = firstNameOf(userName);
    if (firstName == null) return '${_getGreeting()}!';
    return '${_getGreeting()} $firstName!';
  }

  String _getSubtitleText() {
    if (isOffline) {
      return 'Working offline - some features may be limited';
    }
    return 'Manage Your Manufacturing Operations Efficiently';
  }

  /// The card's height: its padding around the 56-wide picture.
  static const double height = 24 * 2 + 56;

  @override
  Widget build(BuildContext context) {
    if (isLoading) {
      return const SkeletonCard(
        margin: EdgeInsets.only(bottom: 16),
        radius: 16,
        height: height,
      );
    }

    final theme = Theme.of(context);
    double rs(double size) {
      final w = MediaQuery.of(context).size.width;
      final scale = (w / 390.0).clamp(0.85, 1.2);
      return size * scale;
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: theme.primaryColor,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: theme.primaryColor.withValues(alpha: 0.3),
            offset: const Offset(0, 4),
            blurRadius: 12,
            spreadRadius: 0,
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  buildGreetingText(),
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: rs(17),
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.1,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _getSubtitleText(),
                  style: TextStyle(
                    color: isOffline
                        ? Colors.orange[200]
                        : Colors.white.withValues(alpha: 0.9),
                    fontSize: rs(12),
                    letterSpacing: 0,
                    fontWeight: FontWeight.w400,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          _buildUserAvatar(),
        ],
      ),
    );
  }

  Widget _buildUserAvatar() {
    final widget = userAvatarWidget;
    final image = userAvatar;

    return Container(
      width: 56,
      height: 56,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.3),
          width: 2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.2),
            offset: const Offset(0, 2),
            blurRadius: 8,
          ),
        ],
      ),
      child: ClipOval(
        child:
            widget ??
            (image != null
                ? Image(
                    image: image,
                    fit: BoxFit.cover,
                    errorBuilder: (context, error, stackTrace) {
                      return Container(
                        color: AppStyle.primaryColor.withValues(alpha: 0.2),
                        child: Icon(
                          Icons.person,
                          color: Colors.white.withValues(alpha: 0.8),
                          size: 28,
                        ),
                      );
                    },
                  )
                : Container(
                    color: Colors.white.withValues(alpha: 0.2),
                    child: Icon(
                      Icons.person,
                      color: Colors.white.withValues(alpha: 0.8),
                      size: 28,
                    ),
                  )),
      ),
    );
  }
}

/// The user's picture, drawn like the Rental app's `OdooAvatar`: the photo when
/// there is one (a PNG or JPEG, or an SVG, which is what Odoo hands out as the
/// default avatar), otherwise a person on a soft background.
///
/// While the picture is on its way ([loading]) and there is none yet, it is one
/// solid block shimmering in the colours every placeholder in the app shares,
/// instead of the person icon, which would read as "this user has no picture".
/// A picture already there is never covered by it.
class DashboardAvatar extends StatelessWidget {
  final Uint8List? imageBytes;
  final bool loading;
  final double size;
  final double iconSize;

  const DashboardAvatar({
    super.key,
    required this.imageBytes,
    this.loading = false,
    this.size = 56,
    this.iconSize = 28,
  });

  /// Whether [bytes] hold an SVG document.
  static bool isSvg(Uint8List bytes) {
    final head = utf8.decode(
      bytes.sublist(0, math.min(100, bytes.length)),
      allowMalformed: true,
    );
    return head.contains('<svg');
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bytes = imageBytes;

    Widget placeholder() => Container(
      width: size,
      height: size,
      color: isDark ? Colors.grey[700] : Colors.grey[100],
      child: Center(
        child: Icon(
          HugeIcons.strokeRoundedUser,
          size: iconSize,
          color: isDark ? Colors.grey[400] : Colors.grey[600],
        ),
      ),
    );

    if (bytes == null || bytes.isEmpty) {
      if (loading) {
        // The ring around it clips this to a circle.
        return SkeletonShimmer(
          child: Container(width: size, height: size, color: Colors.white),
        );
      }
      return placeholder();
    }

    if (isSvg(bytes)) {
      return SvgPicture.memory(
        bytes,
        width: size,
        height: size,
        fit: BoxFit.cover,
        placeholderBuilder: (context) => placeholder(),
      );
    }
    return Image.memory(
      bytes,
      width: size,
      height: size,
      fit: BoxFit.cover,
      errorBuilder: (context, error, stackTrace) => placeholder(),
    );
  }
}
