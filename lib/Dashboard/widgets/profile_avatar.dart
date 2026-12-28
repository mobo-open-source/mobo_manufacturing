import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../globals.dart';
import '../../shared/utils/image_utils.dart' show isSvgBytes;
import '../../shared/widgets/skeleton.dart';

/// The user's picture in the top bar: the photo (a PNG or JPEG, or the SVG
/// Odoo hands out as the default avatar) in a circle, or a person on the brand
/// colour when there is none.
///
/// While the profile is on its way ([loading]) and there is no picture yet, it
/// is a circle of the same size shimmering in the colours every placeholder in
/// the app shares, so the top bar does not jump when the picture arrives. A
/// picture already on screen is never covered by it.
class ProfileAvatar extends StatelessWidget {
  final Uint8List? imageBytes;
  final bool loading;
  final double radius;

  const ProfileAvatar({
    super.key,
    required this.imageBytes,
    this.loading = false,
    this.radius = 20,
  });

  @override
  Widget build(BuildContext context) {
    final bytes = imageBytes;
    final hasPicture = bytes != null && bytes.isNotEmpty;
    final size = radius * 2;

    if (loading && !hasPicture) {
      return SkeletonShimmer(child: SkeletonCircle(size: size));
    }

    return CircleAvatar(
      radius: radius,
      backgroundColor: AppStyle.primaryColor,
      child: !hasPicture
          ? const Icon(HugeIcons.strokeRoundedUser, color: Colors.white)
          : ClipOval(
              child: isSvgBytes(bytes)
                  ? SvgPicture.memory(
                      bytes,
                      width: size,
                      height: size,
                      fit: BoxFit.cover,
                    )
                  : Image.memory(
                      bytes,
                      width: size,
                      height: size,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => const Icon(
                        HugeIcons.strokeRoundedUser,
                        color: Colors.white,
                      ),
                    ),
            ),
    );
  }
}
