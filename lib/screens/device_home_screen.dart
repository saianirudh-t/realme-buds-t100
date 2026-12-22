import 'package:flutter/material.dart';

import '../controllers/buds_controller.dart';
import '../models/buds_models.dart';
import '../theme/realme_theme.dart';
import '../widgets/battery_row.dart';
import '../widgets/buds_hero_painter.dart';
import '../widgets/eq_curve_widget.dart';
import 'find_earbuds_screen.dart';
import 'firmware_screen.dart';
import 'protocol_inspector_screen.dart';
import 'touch_controls_screen.dart';

class DeviceHomeScreen extends StatelessWidget {
  const DeviceHomeScreen({super.key, required this.controller});

  final BudsController controller;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final subtextColor =
        isDark ? RealmeColors.darkSubtext : RealmeColors.lightSubtext;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              controller.deviceName,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 1),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: controller.isConnected
                        ? (controller.isDemoMode
                            ? RealmeColors.amber
                            : RealmeColors.green)
                        : Colors.grey,
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    _statusLabel(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: subtextColor,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: controller.rfcommConnected
                ? 'Refresh status & battery'
                : 'Reconnect realme Buds T100',
            icon: controller.isBusy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    controller.isConnected && !controller.isDemoMode
                        ? Icons.bluetooth_connected_rounded
                        : Icons.bluetooth_searching_rounded,
                  ),
            onPressed: controller.isBusy
                ? null
                : () async {
                    if (controller.rfcommConnected && !controller.isDemoMode) {
                      await controller.refreshBatteryNow();
                    } else {
                      await controller.reconnectNow();
                    }
                  },
          ),
          PopupMenuButton<String>(
            tooltip: 'More options',
            icon: const Icon(Icons.more_vert_rounded),
            onSelected: (value) {
              switch (value) {
                case 'theme':
                  controller.setDarkMode(!controller.darkMode);
                  break;
                case 'demo':
                  if (controller.isDemoMode) {
                    controller.reconnectNow();
                  } else {
                    controller.enableDemoMode();
                  }
                  break;
                case 'bt_settings':
                  controller.openBluetoothSettings();
                  break;
                case 'inspector':
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          ProtocolInspectorScreen(controller: controller),
                    ),
                  );
                  break;
                case 'guide':
                  _showUserGuideSheet(context);
                  break;
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem<String>(
                value: 'theme',
                child: Row(
                  children: [
                    Icon(
                      controller.darkMode
                          ? Icons.light_mode_rounded
                          : Icons.dark_mode_rounded,
                      size: 18,
                    ),
                    const SizedBox(width: 10),
                    Text(controller.darkMode ? 'Light Theme' : 'Dark Theme'),
                  ],
                ),
              ),
              if (controller.isNativeBluetoothAvailable)
                const PopupMenuItem<String>(
                  value: 'bt_settings',
                  child: Row(
                    children: [
                      Icon(Icons.bluetooth_rounded, size: 18),
                      SizedBox(width: 10),
                      Text('Bluetooth Settings'),
                    ],
                  ),
                ),
              PopupMenuItem<String>(
                value: 'demo',
                child: Row(
                  children: [
                    Icon(
                      controller.isDemoMode
                          ? Icons.link_rounded
                          : Icons.play_circle_outline_rounded,
                      size: 18,
                    ),
                    const SizedBox(width: 10),
                    Text(controller.isDemoMode ? 'Exit Demo Mode' : 'Demo Mode'),
                  ],
                ),
              ),
              const PopupMenuItem<String>(
                value: 'inspector',
                child: Row(
                  children: [
                    Icon(Icons.terminal_rounded, size: 18),
                    SizedBox(width: 10),
                    Text('Protocol Inspector'),
                  ],
                ),
              ),
              const PopupMenuItem<String>(
                value: 'guide',
                child: Row(
                  children: [
                    Icon(Icons.menu_book_rounded, size: 18),
                    SizedBox(width: 10),
                    Text('Pairing & Reset Guide'),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: RefreshIndicator(
        color: RealmeColors.yellowDeep,
            onRefresh: () async {
              if (controller.isDemoMode) {
                await Future<void>.delayed(const Duration(milliseconds: 400));
              } else {
                await controller.refreshBatteryNow();
              }
            },
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
          children: [
            if (controller.isDemoMode) ...[
              _DemoBanner(onConnectTap: controller.reconnectNow),
              const SizedBox(height: 8),
            ],

            // Hero illustration of realme Buds T100
            BudsHeroIllustration(
              colorway: controller.colorway,
              connected: controller.isConnected,
              gameMode: controller.gameMode,
            ),

            // Colorway quick picker (Pop White / Punk Black / Jazz Blue / Rockin' Red)
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: BudsColorway.values.map((variant) {
                final selected = variant == controller.colorway;
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  child: Tooltip(
                    message: variant.label,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: () => controller.setColorway(variant),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        width: selected ? 26 : 20,
                        height: selected ? 26 : 20,
                        decoration: BoxDecoration(
                          color: variant.shellColor,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: selected
                                ? RealmeColors.yellow
                                : (isDark
                                    ? Colors.white24
                                    : Colors.black12),
                            width: selected ? 2.5 : 1.2,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 6),
            Center(
              child: Text(
                controller.colorway.label,
                style: TextStyle(fontSize: 12, color: subtextColor),
              ),
            ),

            const SizedBox(height: 18),

            // Always-visible PC <-> Mobile Handoff Switch (auto-enables Bluetooth if OFF)
            _HostSwitchCard(controller: controller),

            const SizedBox(height: 14),

            if (!controller.isConnected) ...[
              SectionCard(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 22,
                ),
                child: Column(
                  children: [
                    Icon(
                      Icons.bluetooth_disabled_rounded,
                      size: 36,
                      color: subtextColor,
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Earbuds Not Connected',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Open the charging case or take out your earbuds. '
                      'Battery status, Sound Effects, Game Mode, and controls '
                      'will appear automatically once connected.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12.5, color: subtextColor),
                    ),
                  ],
                ),
              ),
            ] else ...[
              // Battery cards (L / R / Case)
              BatteryRow(
                battery: controller.battery,
                onRefresh: () {
                  if (controller.isDemoMode) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Showing simulated battery in Demo Mode. Connect your Buds T100 for live telemetry.',
                        ),
                        duration: Duration(seconds: 2),
                      ),
                    );
                  } else {
                    controller.refreshBatteryNow();
                  }
                },
              ),
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _batteryCaption(),
                        style: TextStyle(fontSize: 11, color: subtextColor),
                      ),
                    ),
                    if (!controller.isDemoMode)
                      TextButton(
                        onPressed: controller.refreshBatteryNow,
                        style: TextButton.styleFrom(
                          foregroundColor: RealmeColors.yellowDeep,
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        child: const Text(
                          'Refresh',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
              ),

              const SizedBox(height: 18),

              // Sound Effects (EQ) card
              SectionCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const _IconBadge(icon: Icons.graphic_eq_rounded),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Sound Effects',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                controller.soundPreset.title,
                                style:
                                    TextStyle(fontSize: 12, color: subtextColor),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    EqCurvePreview(preset: controller.soundPreset),
                    const SizedBox(height: 14),
                    Row(
                      children: SoundPreset.values.map((preset) {
                        final active = preset == controller.soundPreset;
                        return Expanded(
                          child: Padding(
                            padding: EdgeInsets.only(
                              right: preset != SoundPreset.values.last ? 8 : 0,
                            ),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(14),
                              onTap: () => controller.setSoundPreset(preset),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 220),
                                padding:
                                    const EdgeInsets.symmetric(vertical: 11),
                                decoration: BoxDecoration(
                                  color: active
                                      ? RealmeColors.yellow
                                      : (isDark
                                          ? Colors.white.withValues(alpha: 0.06)
                                          : const Color(0xFFF3F4F6)),
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  preset.title,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: active
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: active
                                        ? RealmeColors.lightText
                                        : (isDark
                                            ? RealmeColors.darkText
                                            : RealmeColors.lightText),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      controller.soundPreset.subtitle,
                      style: TextStyle(fontSize: 12, color: subtextColor),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 14),

              // Volume Enhancer (102dB) & Game Mode (88ms)
              SectionCard(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
                child: Column(
                  children: [
                    _ToggleRow(
                      icon: Icons.volume_up_rounded,
                      title: 'Volume Enhancer',
                      subtitle: 'Boost max output from 97dB up to 102dB',
                      value: controller.volumeEnhancer,
                      onChanged: (next) async {
                        if (next && !controller.volumeWarningAcknowledged) {
                          final confirmed =
                              await _showVolumeWarningDialog(context);
                          if (!confirmed) return;
                          await controller.acknowledgeVolumeWarning();
                        }
                        await controller.setVolumeEnhancer(next);
                      },
                    ),
                    const Divider(),
                    _ToggleRow(
                      icon: Icons.sports_esports_rounded,
                      title: 'Game Mode',
                      subtitle: controller.gameMode
                          ? '88ms super low latency active'
                          : 'Reduce audio delay for gaming & video',
                      value: controller.gameMode,
                      trailingBadge: controller.gameMode ? '88ms' : null,
                      onChanged: controller.setGameMode,
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 14),

              // Device settings list (matching realme Link)
              SectionCard(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
                child: Column(
                  children: [
                    _NavRow(
                      icon: Icons.touch_app_rounded,
                      title: 'Button Settings',
                      subtitle: 'Customize double tap, triple tap & hold',
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              TouchControlsScreen(controller: controller),
                        ),
                      ),
                    ),
                    const Divider(),
                    _NavRow(
                      icon: Icons.notifications_active_outlined,
                      title: 'Find My Earbuds',
                      subtitle: 'Play a chime to locate L or R earbud',
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              FindEarbudsScreen(controller: controller),
                        ),
                      ),
                    ),
                    const Divider(),
                    _NavRow(
                      icon: Icons.system_update_rounded,
                      title: 'Firmware Update',
                      subtitle: controller.firmwareVersion,
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => FirmwareScreen(controller: controller),
                        ),
                      ),
                    ),
                    const Divider(),
                    _NavRow(
                      icon: Icons.terminal_rounded,
                      title: 'Device Info & Protocol Inspector',
                      subtitle: controller.deviceAddress ??
                          'View raw hex packets & Bluetooth transport',
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              ProtocolInspectorScreen(controller: controller),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 18),

            // Bottom Connect / Disconnect button
            SizedBox(
              width: double.infinity,
            child: controller.rfcommConnected && !controller.isDemoMode
                  ? OutlinedButton.icon(
                      onPressed: controller.disconnect,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: RealmeColors.red,
                        side: const BorderSide(color: RealmeColors.red),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      icon: const Icon(Icons.bluetooth_disabled_rounded),
                      label: const Text(
                        'Disconnect Earbuds',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    )
                  : ElevatedButton.icon(
                      onPressed: controller.isBusy
                          ? null
                          : controller.reconnectNow,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: RealmeColors.yellow,
                        foregroundColor: RealmeColors.lightText,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      icon: const Icon(Icons.bluetooth_searching_rounded),
                      label: Text(
                        controller.isBusy
                            ? 'Connecting...'
                            : (controller.isDemoMode
                                ? 'Exit Demo & Connect Buds'
                                : 'Reconnect Earbuds'),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  String _statusLabel() => controller.connectionLabel;

  String _batteryCaption() {
    if (!controller.isConnected) return 'Earbuds disconnected';
    final ts = controller.lastBatteryUpdate;
    if (ts == null) return 'Battery source: ${controller.battery.source}';
    final hh = ts.hour.toString().padLeft(2, '0');
    final mm = ts.minute.toString().padLeft(2, '0');
    final ss = ts.second.toString().padLeft(2, '0');
    return 'Live (${controller.battery.source}) · Updated $hh:$mm:$ss';
  }

  Future<bool> _showVolumeWarningDialog(BuildContext context) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Enable Volume Enhancer?'),
        content: const Text(
          'Volume Enhancer raises maximum output from 97dB up to 102dB. '
          'Listening at high volume for extended periods may affect hearing '
          'and can slightly reduce battery life.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: RealmeColors.yellow,
              foregroundColor: RealmeColors.lightText,
              elevation: 0,
            ),
            child: const Text('Enable'),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  void _showUserGuideSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: const [
            Text(
              'realme Buds T100 Quick Guide',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            SizedBox(height: 14),
            Text(
              'Pairing Mode',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            SizedBox(height: 4),
            Text(
              'Open the charging case with both earbuds inside, or take both earbuds out. '
              'In Android Bluetooth settings, pair "realme Buds T100" first, then connect inside this app.',
            ),
            SizedBox(height: 12),
            Text(
              'Factory Reset',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            SizedBox(height: 4),
            Text(
              'Remove both earbuds from the case and press and hold the touch area on both earbuds '
              'simultaneously for 10 seconds until pairing resets.',
            ),
            SizedBox(height: 12),
            Text(
              'Default Touch Gestures',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            SizedBox(height: 4),
            Text(
              '• Double tap: Play/Pause or Answer/End call\n'
              '• Triple tap: Next track\n'
              '• Hold one earbud: Reject incoming call\n'
              '• Hold both earbuds: Toggle Game Mode / Switch EQ',
            ),
          ],
        ),
      ),
    );
  }
}

class _DemoBanner extends StatelessWidget {
  const _DemoBanner({required this.onConnectTap});

  final VoidCallback onConnectTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: isDark ? RealmeColors.yellowSoftDark : RealmeColors.yellowSoft,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.info_outline_rounded,
            size: 18,
            color: RealmeColors.yellowDeep,
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Previewing in Demo Mode',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ),
          TextButton(
            onPressed: onConnectTap,
            style: TextButton.styleFrom(
              foregroundColor: RealmeColors.yellowDeep,
              visualDensity: VisualDensity.compact,
            ),
            child: const Text(
              'Connect',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

class _IconBadge extends StatelessWidget {
  const _IconBadge({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        color: isDark ? RealmeColors.yellowSoftDark : RealmeColors.yellowSoft,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(icon, size: 20, color: RealmeColors.yellowDeep),
    );
  }
}

class _ToggleRow extends StatelessWidget {
  const _ToggleRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    this.trailingBadge,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  final String? trailingBadge;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          _IconBadge(icon: icon),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (trailingBadge != null) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: RealmeColors.yellow,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          trailingBadge!,
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: RealmeColors.lightText,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark
                        ? RealmeColors.darkSubtext
                        : RealmeColors.lightSubtext,
                  ),
                ),
              ],
            ),
          ),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}

class _NavRow extends StatelessWidget {
  const _NavRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: [
            _IconBadge(icon: icon),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark
                          ? RealmeColors.darkSubtext
                          : RealmeColors.lightSubtext,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              color: isDark
                  ? RealmeColors.darkSubtext
                  : RealmeColors.lightSubtext,
            ),
          ],
        ),
      ),
    );
  }
}

class _HostSwitchCard extends StatelessWidget {
  const _HostSwitchCard({required this.controller});

  final BudsController controller;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final subtext =
        isDark ? RealmeColors.darkSubtext : RealmeColors.lightSubtext;
    final activeHost = controller.activeHostRole;
    final hasPeer = controller.hasPeerOnline;
    final peerName = controller.oppositeRole == 'pc' ? 'PC' : 'Mobile';

    String caption;
    if (controller.isSwitchingHost && controller.switchingLabel != null) {
      caption = controller.switchingLabel!;
    } else if (hasPeer) {
      final btNote = controller.peerRadioEnabled
          ? 'BT on'
          : 'BT off (will auto-enable)';
      caption = 'Peer $peerName linked via Bluetooth · $btNote';
    } else {
      caption =
          'Bluetooth-only switch · Tap PC or Mobile (auto-enables BT)';
    }

    return SectionCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.06)
                  : const Color(0xFFF1F3F6),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _HostSegmentButton(
                    icon: Icons.laptop_windows_rounded,
                    label: 'PC',
                    active: activeHost == 'pc',
                    busy: controller.isSwitchingHost,
                    onTap: () => _handleSwitch(context, 'pc'),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: _HostSegmentButton(
                    icon: Icons.smartphone_rounded,
                    label: 'Mobile',
                    active: activeHost == 'mobile',
                    busy: controller.isSwitchingHost,
                    onTap: () => _handleSwitch(context, 'mobile'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: controller.isSwitchingHost
                        ? RealmeColors.amber
                        : (hasPeer ? RealmeColors.green : Colors.grey),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    caption,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: subtext),
                  ),
                ),
                if (controller.isSwitchingHost) ...[
                  const SizedBox(width: 8),
                  const SizedBox(
                    width: 13,
                    height: 13,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: RealmeColors.yellowDeep,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _handleSwitch(BuildContext context, String role) async {
    final msg = await controller.switchConnectionTo(role);
    if (msg != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }
}

class _HostSegmentButton extends StatelessWidget {
  const _HostSegmentButton({
    required this.icon,
    required this.label,
    required this.active,
    required this.busy,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return InkWell(
      borderRadius: BorderRadius.circular(11),
      onTap: busy ? null : onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: active ? RealmeColors.yellow : Colors.transparent,
          borderRadius: BorderRadius.circular(11),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 18,
              color: active
                  ? RealmeColors.lightText
                  : (isDark
                      ? RealmeColors.darkSubtext
                      : RealmeColors.lightSubtext),
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                color: active
                    ? RealmeColors.lightText
                    : (isDark
                        ? RealmeColors.darkText
                        : RealmeColors.lightText),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
