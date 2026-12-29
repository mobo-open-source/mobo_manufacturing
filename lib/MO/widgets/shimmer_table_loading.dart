import 'package:flutter/material.dart';

import '../../shared/widgets/skeleton.dart';

/// Loading placeholder for the MO sub-pages that are a titled card holding a
/// table — Overview, Inventory Moves and Traceability — in place of a spinner.
///
/// Shaped like the real page: the card has the margin, padding and radius of
/// `MoTableCard`, a title, a header row and rows of cells, so the table takes
/// the skeleton's place without a jump. [withHeaderCard] adds the summary card
/// the Overview page shows above its table.
///
/// Not scrollable: it is a stand-in, and rows past the bottom edge are simply
/// clipped.
class MoTablePageShimmer extends StatelessWidget {
  /// Adds the summary card shown above the table on the Overview page.
  final bool withHeaderCard;

  /// Columns drawn in the header and in every row.
  final int columns;

  /// Rows under the header.
  final int rows;

  const MoTablePageShimmer({
    super.key,
    this.withHeaderCard = false,
    this.columns = 4,
    this.rows = 6,
  });

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (withHeaderCard)
            SkeletonCard(
              margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              radius: 16,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SkeletonBar(widthFactor: 0.45, height: 18),
                  const SizedBox(height: 16),
                  for (var i = 0; i < 4; i++) ...[
                    Row(
                      children: const [
                        Expanded(
                          flex: 2,
                          child: SkeletonBar(widthFactor: 0.7, height: 12),
                        ),
                        SizedBox(width: 24),
                        Expanded(
                          flex: 3,
                          child: SkeletonBar(widthFactor: 0.8, height: 12),
                        ),
                      ],
                    ),
                    if (i < 3) const SizedBox(height: 14),
                  ],
                ],
              ),
            ),
          SkeletonCard(
            margin: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            radius: 16,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SkeletonBar(width: 140, height: 18),
                const SizedBox(height: 24),
                _row(height: 14),
                for (var i = 0; i < rows; i++) ...[
                  const SizedBox(height: 22),
                  _row(height: 12),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// One table row: [columns] cells of different lengths, so it reads as text
  /// rather than as a grid of identical blocks.
  Widget _row({required double height}) {
    const lengths = [0.9, 0.6, 0.75, 0.5, 0.8, 0.65];
    return Row(
      children: [
        for (var c = 0; c < columns; c++) ...[
          if (c > 0) const SizedBox(width: 16),
          Expanded(
            child: SkeletonBar(
              widthFactor: lengths[c % lengths.length],
              height: height,
            ),
          ),
        ],
      ],
    );
  }
}
