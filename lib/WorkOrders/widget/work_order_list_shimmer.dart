import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../shared/widgets/skeleton.dart';

/// Loading placeholder for the work order list: solid blocks the size of a
/// work order card, each one shimmering as a whole, so the real cards take
/// their place without a jump.
///
/// The blocks are plain — nothing is drawn on them. There are as many as it
/// takes to fill the space it is given, whatever the screen: a short phone and
/// a tall tablet both open on a full screen of blocks, never a few of them
/// above an empty page.
///
/// Not scrollable: it is a stand-in, and blocks past the bottom edge are
/// clipped.
class WorkOrderListShimmer extends StatelessWidget {
  /// How many blocks to draw when the space has no height to measure.
  final int count;

  const WorkOrderListShimmer({super.key, this.count = 5});

  /// Between a card with its Start / Done buttons (about 215) and one without
  /// them (about 167).
  static const double cardHeight = 200;

  /// The vertical margin between two cards.
  static const double cardMargin = 8;

  /// How many blocks cover [height]: the last one is allowed to run past it.
  static int blocksFor(double height, {int fallback = 5}) {
    if (!height.isFinite) return fallback;
    const step = cardHeight + 2 * cardMargin;
    return math.max(1, (height / step).ceil());
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final blocks = blocksFor(constraints.maxHeight, fallback: count);
        return SingleChildScrollView(
          physics: const NeverScrollableScrollPhysics(),
          child: Column(
            children: [
              for (var i = 0; i < blocks; i++)
                const SkeletonCard(
                  margin: EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: cardMargin,
                  ),
                  radius: 12,
                  height: cardHeight,
                ),
            ],
          ),
        );
      },
    );
  }
}
