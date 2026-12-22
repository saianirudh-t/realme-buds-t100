import 'package:flutter/material.dart';

import '../models/buds_models.dart';
import '../theme/realme_theme.dart';

class BatteryRow extends StatelessWidget {
  const BatteryRow({
    super.key,
    required this.battery,
    required this.onRefresh,
  });

  final BatteryStatus battery;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _BatteryTile(
            badge: 'L',
            label: 'Left',
            level: battery.left,
            charging: battery.leftCharging,
            onTap: onRefresh,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _BatteryTile(
            badge: 'R',
            label: 'Right',
            level: battery.right,
            charging: battery.rightCharging,
            onTap: onRefresh,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _BatteryTile(
            badge: 'C',
            label: 'Case',
            level: battery.caseLevel,
            charging: battery.caseCharging,
            isCase: true,
            onTap: onRefresh,
          ),
        ),
      ],
    );
  }
}

class _BatteryTile extends StatelessWidget {
  const _BatteryTile({
    required this.badge,
    required this.label,
    required this.level,
    required this.charging,
    required this.onTap,
    this.isCase = false,
  });

  final String badge;
  final String label;
  final int? level;
  final bool charging;
  final bool isCase;
  final VoidCallback onTap;

  Color _levelColor(int? value) {
    if (value == null) return Colors.grey;
    if (value <= 15) return RealmeColors.red;
    if (value <= 30) return RealmeColors.amber;
    return RealmeColors.green;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final color = _levelColor(level);
    final percentText = level != null ? '$level%' : '--';
    final progress = level != null ? (level! / 100.0).clamp(0.0, 1.0) : 0.0;

    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        decoration: BoxDecoration(
          color: isDark ? RealmeColors.darkCard : RealmeColors.lightCard,
          borderRadius: BorderRadius.circular(18),
          boxShadow: isDark
              ? const []
              : [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.03),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: isDark
                        ? RealmeColors.yellowSoftDark
                        : RealmeColors.yellowSoft,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  alignment: Alignment.center,
                  child: isCase
                      ? const Icon(
                          Icons.cases_outlined,
                          size: 14,
                          color: RealmeColors.yellowDeep,
                        )
                      : Text(
                          badge,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: RealmeColors.yellowDeep,
                          ),
                        ),
                ),
                const Spacer(),
                if (charging)
                  const Icon(
                    Icons.bolt_rounded,
                    size: 16,
                    color: RealmeColors.green,
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              percentText,
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.4,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: isDark
                    ? RealmeColors.darkSubtext
                    : RealmeColors.lightSubtext,
              ),
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 5,
                backgroundColor: isDark
                    ? Colors.white.withValues(alpha: 0.08)
                    : const Color(0xFFECEEF2),
                valueColor: AlwaysStoppedAnimation<Color>(color),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
