import 'package:flutter/material.dart';

import '../controllers/buds_controller.dart';
import '../models/buds_models.dart';
import '../protocol/oppo_buds_protocol.dart';
import '../theme/realme_theme.dart';

class ProtocolInspectorScreen extends StatefulWidget {
  const ProtocolInspectorScreen({super.key, required this.controller});

  final BudsController controller;

  @override
  State<ProtocolInspectorScreen> createState() =>
      _ProtocolInspectorScreenState();
}

class _ProtocolInspectorScreenState extends State<ProtocolInspectorScreen> {
  final TextEditingController _hexController = TextEditingController();

  @override
  void dispose() {
    _hexController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final subtext =
        isDark ? RealmeColors.darkSubtext : RealmeColors.lightSubtext;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Device Info & Protocol'),
        actions: [
          IconButton(
            tooltip: 'Clear logs',
            icon: const Icon(Icons.delete_outline_rounded),
            onPressed: c.clearLogs,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
            child: SectionCard(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _InfoRow(label: 'Model', value: c.deviceName),
                  _InfoRow(
                    label: 'Address',
                    value: c.deviceAddress ?? 'Not paired',
                  ),
                  _InfoRow(label: 'Backend', value: c.activeBackendLabel),
                  _InfoRow(label: 'Transport', value: c.transportMode.label),
                  const _InfoRow(
                    label: 'Service UUID',
                    value: OppoBudsProtocol.serviceUuid,
                    mono: true,
                  ),
                  _InfoRow(label: 'Product ID', value: c.productId ?? '—'),
                  _InfoRow(label: 'Firmware', value: c.firmwareVersion),
                ],
              ),
            ),
          ),

          // Quick command chips
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                _QuickChip(
                  label: 'Battery (0x0106)',
                  onTap: c.requestBattery,
                ),
                _QuickChip(
                  label: 'Info (0x0101)',
                  onTap: c.requestDeviceInfo,
                ),
                _QuickChip(
                  label: 'Product ID (0x0103)',
                  onTap: c.requestProductId,
                ),
                _QuickChip(
                  label: 'Caps (0x0104)',
                  onTap: c.requestCapabilities,
                ),
                _QuickChip(
                  label: 'State (0x0105)',
                  onTap: c.requestState,
                ),
                _QuickChip(
                  label: 'FW (0x0107)',
                  onTap: c.requestFirmware,
                ),
                _QuickChip(
                  label: c.gameMode ? 'Game OFF' : 'Game ON',
                  onTap: () => c.setGameMode(!c.gameMode),
                ),
              ],
            ),
          ),

          const SizedBox(height: 10),

          // Log list
          Expanded(
            child: c.logs.isEmpty
                ? Center(
                    child: Text(
                      'No protocol frames recorded yet.',
                      style: TextStyle(color: subtext),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                    itemCount: c.logs.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 6),
                    itemBuilder: (context, index) {
                      final entry = c.logs[index];
                      return _LogTile(entry: entry);
                    },
                  ),
          ),

          // Manual hex sender
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              decoration: BoxDecoration(
                color: isDark ? RealmeColors.darkCard : Colors.white,
                border: Border(
                  top: BorderSide(
                    color: isDark
                        ? RealmeColors.darkDivider
                        : RealmeColors.lightDivider,
                  ),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _hexController,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 13,
                      ),
                      decoration: InputDecoration(
                        hintText: 'AA 09 00 00 06 01 01 00 00',
                        hintStyle: TextStyle(color: subtext, fontSize: 12),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 11,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: () {
                      final text = _hexController.text.trim();
                      if (text.isNotEmpty) {
                        c.sendRawHex(text);
                      }
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: RealmeColors.yellow,
                      foregroundColor: RealmeColors.lightText,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text(
                      'Send',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.label,
    required this.value,
    this.mono = false,
  });

  final String label;
  final String value;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final subtext =
        isDark ? RealmeColors.darkSubtext : RealmeColors.lightSubtext;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Text(label, style: TextStyle(fontSize: 12, color: subtext)),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: mono ? 11 : 12.5,
                fontWeight: FontWeight.w600,
                fontFamily: mono ? 'monospace' : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _QuickChip extends StatelessWidget {
  const _QuickChip({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ActionChip(
        label: Text(
          label,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        ),
        onPressed: onTap,
      ),
    );
  }
}

class _LogTile extends StatelessWidget {
  const _LogTile({required this.entry});

  final ProtocolLogEntry entry;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final Color badgeColor;
    final String badgeText;

    switch (entry.direction) {
      case LogDirection.tx:
        badgeColor = RealmeColors.yellowDeep;
        badgeText = 'TX';
        break;
      case LogDirection.rx:
        badgeColor = RealmeColors.green;
        badgeText = 'RX';
        break;
      case LogDirection.sys:
        badgeColor = Colors.blueGrey;
        badgeText = 'SYS';
        break;
    }

    final t = entry.timestamp;
    final timeStr =
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isDark ? RealmeColors.darkCard : Colors.white,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  badgeText,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: badgeColor,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  entry.title,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                timeStr,
                style: TextStyle(
                  fontSize: 11,
                  color: isDark
                      ? RealmeColors.darkSubtext
                      : RealmeColors.lightSubtext,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          SelectableText(
            entry.hex,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5),
          ),
          if (entry.note != null && entry.note!.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              entry.note!,
              style: TextStyle(
                fontSize: 11,
                color: isDark
                    ? RealmeColors.darkSubtext
                    : RealmeColors.lightSubtext,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
