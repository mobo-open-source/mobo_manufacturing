import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';
import '../../shared/widgets/skeleton.dart';

/// Shimmer placeholder for MO list loading state
class ManufacturingOrderShimmer extends StatelessWidget {
  const ManufacturingOrderShimmer({super.key});

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      itemCount: 20,
      itemBuilder: (context, index) {
        return Shimmer.fromColors(
          baseColor: ShimmerPalette.base(context),
          highlightColor: ShimmerPalette.highlight(context),
          child: Card(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            child: ListTile(
              title: Container(height: 16, width: 100, color: Colors.white),
              subtitle: Container(
                margin: const EdgeInsets.only(top: 8),
                height: 14,
                width: 150,
                color: Colors.white,
              ),
              trailing: Container(height: 20, width: 60, color: Colors.white),
            ),
          ),
        );
      },
    );
  }
}
