import 'package:flutter/material.dart';

import '../controllers/buds_controller.dart';
import '../theme/realme_theme.dart';

class FirmwareScreen extends StatelessWidget {
  const FirmwareScreen({super.key, required this.controller});

  final BudsController controller;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final subtext =
        isDark ? RealmeColors.darkSubtext : RealmeColors.lightSubtext;

    return Scaffold(
      appBar: AppBar(title: const Text('Firmware Update')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            SectionCard(
              padding: const EdgeInsets.symmetric(vertical: 30, horizontal: 20),
              child: Column(
                children: [
                  Container(
                    width: 68,
                    height: 68,
                    decoration: BoxDecoration(
                      color: isDark
                          ? RealmeColors.yellowSoftDark
                          : RealmeColors.yellowSoft,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.verified_rounded,
                      size: 36,
                      color: RealmeColors.yellowDeep,
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'realme Buds T100',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Current version: ${controller.firmwareVersion}',
                    style: TextStyle(fontSize: 14, color: subtext),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: RealmeColors.green.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Text(
                      'Up to date',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: RealmeColors.green,
                      ),
                    ),
                  ),
                  const SizedBox(height: 22),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: controller.checkingFirmware
                          ? null
                          : () {
                              controller.checkFirmwareUpdate();
                              if (!controller.isDemoMode) {
                                controller.requestFirmware();
                              }
                            },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: RealmeColors.yellow,
                        foregroundColor: RealmeColors.lightText,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: controller.checkingFirmware
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text(
                              'Check for Updates',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            SectionCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'OTA Safety Notice',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'To avoid bricking your earbuds, official OTA firmware flashing '
                    'should still be installed via the official realme Link app. '
                    'This screen reads and displays the reported firmware version.',
                    style: TextStyle(fontSize: 13, color: subtext),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
