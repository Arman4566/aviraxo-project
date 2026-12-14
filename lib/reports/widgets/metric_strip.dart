import 'package:flutter/material.dart' hide Text;
import '../../l10n/gtext.dart';
import '../../theme/gp_colors.dart';

class ReportMetric {
  final String label;
  final String value;
  final String sub;
  final IconData icon;
  const ReportMetric(this.label, this.value, this.sub, this.icon);
}

class MetricStrip extends StatelessWidget {
  final List<ReportMetric> metrics;
  const MetricStrip({super.key, required this.metrics});

  @override
  Widget build(BuildContext context) {
    // Taller when the phone's text size is enlarged, so labels never overflow the card.
    final scale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.6);
    return SizedBox(
      height: 132 * scale,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: metrics.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (_, i) => _MetricCard(m: metrics[i]),
      ),
    );
  }
}

class _MetricCard extends StatelessWidget {
  final ReportMetric m;
  const _MetricCard({required this.m});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 200,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: GPColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: GPColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: GPColors.primary.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(m.icon, size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(m.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, height: 1.15)),
              ),
            ],
          ),
          const Spacer(),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(m.value, maxLines: 1, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18)),
          ),
          const SizedBox(height: 4),
          Text(m.sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: GPColors.ink2)),
        ],
      ),
    );
  }
}
