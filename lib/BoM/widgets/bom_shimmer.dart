import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../shared/widgets/skeleton.dart';

/// Loading placeholder for the Bill of Materials list: solid blocks the size of
/// `BomCard` (same margin and radius), each one shimmering as a whole, so the
/// real cards take their place without a jump.
///
/// The blocks are plain — no bars, chips or lines drawn on them. A placeholder
/// that imitates a card's contents piece by piece looks busy and promises a
/// layout the data may not have.
///
/// There are as many as it takes to fill the space it is given, whatever the
/// screen: a short phone and a tall tablet both open on a full screen of
/// blocks, never a few of them above an empty page.
///
/// Not scrollable: it is a stand-in, and blocks past the bottom edge are
/// clipped.
class BomListShimmer extends StatelessWidget {
  /// How many blocks to draw when the space has no height to measure.
  final int count;

  const BomListShimmer({super.key, this.count = 6});

  /// About as tall as a `BomCard` with a reference, a quantity and its counts.
  static const double cardHeight = 124;

  /// The vertical margin a card has, above and below.
  static const double cardMargin = 8;

  /// How many blocks cover [height]: the last one is allowed to run past it.
  static int blocksFor(double height, {int fallback = 6}) {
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

/// Loading placeholder for the Bill of Materials detail and form: a solid block
/// for the header and one for each section, like the cards of the screen they
/// stand in for — and as many sections as it takes to fill the screen.
class BomFormShimmer extends StatelessWidget {
  const BomFormShimmer({super.key});

  /// The header card.
  static const double headerHeight = 132;

  /// A section card, repeated down the screen.
  static const double sectionHeight = 176;

  static const double gap = 16;
  static const double padding = 16;

  /// The heights of the blocks that cover [height], the header first. At least
  /// the header and two sections, and enough that the last one reaches the
  /// bottom edge.
  static List<double> blockHeightsFor(double height) {
    final heights = <double>[headerHeight, sectionHeight, sectionHeight];
    if (!height.isFinite) return heights;

    double used() =>
        padding + heights.fold<double>(0, (sum, block) => sum + block + gap);
    while (used() < height + padding) {
      heights.add(sectionHeight);
    }
    return heights;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final heights = blockHeightsFor(constraints.maxHeight);
        return SingleChildScrollView(
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.all(padding),
          child: Column(
            children: [
              for (var i = 0; i < heights.length; i++) ...[
                if (i > 0) const SizedBox(height: gap),
                SkeletonCard(radius: 16, height: heights[i]),
              ],
            ],
          ),
        );
      },
    );
  }
}
