import 'package:flutter/material.dart';

import '../theme/apple_style.dart';

/// Placeholder rows shown while a library list loads.
class ListSkeleton extends StatelessWidget {
  const ListSkeleton({super.key, this.rows = 8});
  final int rows;

  @override
  Widget build(BuildContext context) {
    final apple = context.apple;
    final c = apple?.fill ?? Theme.of(context).colorScheme.surfaceContainerHigh;
    Widget bar(double w, double h) => Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        color: c,
        borderRadius: BorderRadius.circular(h / 2),
      ),
    );
    return ExcludeSemantics(
      child: ListView.builder(
        physics: const NeverScrollableScrollPhysics(),
        itemCount: rows,
        itemBuilder: (_, i) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              Container(
                width: apple == null ? 52 : 48,
                height: apple == null ? 52 : 48,
                decoration: BoxDecoration(
                  color: c,
                  borderRadius: BorderRadius.circular(apple == null ? 16 : 6),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    bar(160 + (i % 3) * 30.0, 14),
                    const SizedBox(height: 8),
                    bar(100, 12),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
