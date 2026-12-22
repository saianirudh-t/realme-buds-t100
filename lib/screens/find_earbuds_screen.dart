import 'package:flutter/material.dart';

import '../controllers/buds_controller.dart';
import '../theme/realme_theme.dart';

class FindEarbudsScreen extends StatefulWidget {
  const FindEarbudsScreen({super.key, required this.controller});

  final BudsController controller;

  @override
  State<FindEarbudsScreen> createState() => _FindEarbudsScreenState();
}

class _FindEarbudsScreenState extends State<FindEarbudsScreen> {
  @override
  void dispose() {
    widget.controller.stopAllFindEarbuds();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final subtext =
        isDark ? RealmeColors.darkSubtext : RealmeColors.lightSubtext;
    final anyRinging = c.ringingLeft || c.ringingRight;

    return Scaffold(
      appBar: AppBar(title: const Text('Find My Earbuds')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            SectionCard(
              child: Row(
                children: [
                  const Icon(
                    Icons.hearing_rounded,
                    color: RealmeColors.amber,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Remove both earbuds from your ears first. '
                      'Plays a loud locating chime directly into the Left or Right audio channel.',
                      style: TextStyle(fontSize: 13, color: subtext),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: _RingCard(
                    label: 'Left Earbud',
                    shortLabel: 'L',
                    ringing: c.ringingLeft,
                    onTap: () async {
                      final err = await c.toggleFindEarbud(left: true);
                      if (err != null && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(err)),
                        );
                      }
                    },
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: _RingCard(
                    label: 'Right Earbud',
                    shortLabel: 'R',
                    ringing: c.ringingRight,
                    onTap: () async {
                      final err = await c.toggleFindEarbud(left: false);
                      if (err != null && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(err)),
                        );
                      }
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (anyRinging)
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: c.stopAllFindEarbuds,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: RealmeColors.red,
                    side: const BorderSide(color: RealmeColors.red),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: const Icon(Icons.stop_circle_outlined),
                  label: const Text(
                    'Stop Ringing',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            if (!c.isConnected && !c.isDemoMode) ...[
              const SizedBox(height: 12),
              Text(
                'Make sure your realme Buds T100 are connected as your audio output device so you hear the chime.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: subtext),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _RingCard extends StatelessWidget {
  const _RingCard({
    required this.label,
    required this.shortLabel,
    required this.ringing,
    required this.onTap,
  });

  final String label;
  final String shortLabel;
  final bool ringing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        padding: const EdgeInsets.symmetric(vertical: 26, horizontal: 14),
        decoration: BoxDecoration(
          color: ringing
              ? RealmeColors.yellow
              : (isDark ? RealmeColors.darkCard : RealmeColors.lightCard),
          borderRadius: BorderRadius.circular(20),
          boxShadow: isDark
              ? const []
              : [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.04),
                    blurRadius: 14,
                    offset: const Offset(0, 5),
                  ),
                ],
        ),
        child: Column(
          children: [
            Icon(
              ringing
                  ? Icons.volume_up_rounded
                  : Icons.notifications_none_rounded,
              size: 38,
              color: ringing ? RealmeColors.lightText : RealmeColors.yellowDeep,
            ),
            const SizedBox(height: 12),
            Text(
              label,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: ringing
                    ? RealmeColors.lightText
                    : (isDark
                        ? RealmeColors.darkText
                        : RealmeColors.lightText),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              ringing ? 'Ringing · Tap to stop' : 'Play chime ($shortLabel)',
              style: TextStyle(
                fontSize: 12,
                color: ringing
                    ? RealmeColors.lightText.withValues(alpha: 0.75)
                    : (isDark
                        ? RealmeColors.darkSubtext
                        : RealmeColors.lightSubtext),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
