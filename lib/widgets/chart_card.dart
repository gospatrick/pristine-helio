import 'package:flutter/material.dart';
import '../core/theme.dart';

/// ChartCard — wrapper container for fl_chart widgets.
/// Provides consistent padding, title, and styling.
class ChartCard extends StatelessWidget {
  final String title;
  final Widget chart;
  final double height;
  final Widget? trailing;

  const ChartCard({
    super.key,
    required this.title,
    required this.chart,
    this.height = 220,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: AppTheme.cardDecoration(),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                    letterSpacing: 0.3,
                  ),
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: 8),
                trailing!,
              ],
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            height: height,
            child: LayoutBuilder(
              builder: (context, constraints) {
                if (!constraints.maxWidth.isFinite ||
                    constraints.maxWidth < 60) {
                  return const SizedBox.shrink();
                }
                return chart;
              },
            ),
          ),
        ],
      ),
    );
  }
}
