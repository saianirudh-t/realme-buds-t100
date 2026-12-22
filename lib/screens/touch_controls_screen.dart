import 'package:flutter/material.dart';

import '../controllers/buds_controller.dart';
import '../models/buds_models.dart';
import '../theme/realme_theme.dart';

class TouchControlsScreen extends StatefulWidget {
  const TouchControlsScreen({super.key, required this.controller});

  final BudsController controller;

  @override
  State<TouchControlsScreen> createState() => _TouchControlsScreenState();
}

class _TouchControlsScreenState extends State<TouchControlsScreen> {
  int _selectedSide = 1; // 1 = Left, 2 = Right, 3 = Both

  static const List<TouchAction> _doubleTapOptions = [
    TouchAction.playPause,
    TouchAction.nextTrack,
    TouchAction.previousTrack,
    TouchAction.voiceAssistant,
    TouchAction.none,
  ];

  static const List<TouchAction> _tripleTapOptions = [
    TouchAction.nextTrack,
    TouchAction.previousTrack,
    TouchAction.voiceAssistant,
    TouchAction.gameMode,
    TouchAction.none,
  ];

  static const List<TouchAction> _singleHoldOptions = [
    TouchAction.rejectCall,
    TouchAction.volumeDown,
    TouchAction.volumeUp,
    TouchAction.voiceAssistant,
    TouchAction.none,
  ];

  static const List<TouchAction> _bothHoldOptions = [
    TouchAction.gameMode,
    TouchAction.switchEq,
    TouchAction.none,
  ];

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final tc = c.touchControls;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final subtext =
        isDark ? RealmeColors.darkSubtext : RealmeColors.lightSubtext;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Button Settings'),
        actions: [
          TextButton(
            onPressed: () async {
              await c.resetTouchControls();
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Touch controls reset to default.'),
                  duration: Duration(seconds: 2),
                ),
              );
            },
            child: const Text(
              'Reset',
              style: TextStyle(
                color: RealmeColors.yellowDeep,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Side switcher (Left / Right / Both)
          SectionCard(
            padding: const EdgeInsets.all(6),
            child: Row(
              children: [
                _SidePill(
                  label: 'Left Earbud',
                  selected: _selectedSide == 1,
                  onTap: () => setState(() => _selectedSide = 1),
                ),
                _SidePill(
                  label: 'Right Earbud',
                  selected: _selectedSide == 2,
                  onTap: () => setState(() => _selectedSide = 2),
                ),
                _SidePill(
                  label: 'Both',
                  selected: _selectedSide == 3,
                  onTap: () => setState(() => _selectedSide = 3),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          if (_selectedSide == 1 || _selectedSide == 2)
            SectionCard(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
              child: Column(
                children: [
                  _GestureTile(
                    gesture: 'Double Tap',
                    description: 'Tap the upper stem twice',
                    current: _selectedSide == 1
                        ? tc.leftDoubleTap
                        : tc.rightDoubleTap,
                    onTap: () => _pickAction(
                      title:
                          '${_selectedSide == 1 ? "Left" : "Right"} · Double Tap',
                      options: _doubleTapOptions,
                      current: _selectedSide == 1
                          ? tc.leftDoubleTap
                          : tc.rightDoubleTap,
                      onSelected: (action) => c.updateTouchControl(
                        earbudSide: _selectedSide,
                        gestureId: 2,
                        action: action,
                      ),
                    ),
                  ),
                  const Divider(),
                  _GestureTile(
                    gesture: 'Triple Tap',
                    description: 'Tap the upper stem three times',
                    current: _selectedSide == 1
                        ? tc.leftTripleTap
                        : tc.rightTripleTap,
                    onTap: () => _pickAction(
                      title:
                          '${_selectedSide == 1 ? "Left" : "Right"} · Triple Tap',
                      options: _tripleTapOptions,
                      current: _selectedSide == 1
                          ? tc.leftTripleTap
                          : tc.rightTripleTap,
                      onSelected: (action) => c.updateTouchControl(
                        earbudSide: _selectedSide,
                        gestureId: 3,
                        action: action,
                      ),
                    ),
                  ),
                  const Divider(),
                  _GestureTile(
                    gesture: 'Touch & Hold',
                    description: 'Press and hold for 2 seconds',
                    current: _selectedSide == 1 ? tc.leftHold : tc.rightHold,
                    onTap: () => _pickAction(
                      title:
                          '${_selectedSide == 1 ? "Left" : "Right"} · Touch & Hold',
                      options: _singleHoldOptions,
                      current: _selectedSide == 1 ? tc.leftHold : tc.rightHold,
                      onSelected: (action) => c.updateTouchControl(
                        earbudSide: _selectedSide,
                        gestureId: 4,
                        action: action,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            SectionCard(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
              child: _GestureTile(
                gesture: 'Touch & Hold Both Earbuds',
                description: 'Hold L & R touch areas for 2 seconds together',
                current: tc.bothHold,
                onTap: () => _pickAction(
                  title: 'Both Earbuds · Touch & Hold',
                  options: _bothHoldOptions,
                  current: tc.bothHold,
                  onSelected: (action) => c.updateTouchControl(
                    earbudSide: 3,
                    gestureId: 4,
                    action: action,
                  ),
                ),
              ),
            ),

          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              'Note: Out of the box on realme Buds T100, Double Tap answers/ends calls and '
              'plays/pauses music, Triple Tap skips tracks, and holding one bud rejects calls.',
              style: TextStyle(fontSize: 12, color: subtext),
            ),
          ),
        ],
      ),
    );
  }

  void _pickAction({
    required String title,
    required List<TouchAction> options,
    required TouchAction current,
    required ValueChanged<TouchAction> onSelected,
  }) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            ...options.map((action) {
              final active = action == current;
              return ListTile(
                title: Text(
                  action.label,
                  style: TextStyle(
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
                trailing: active
                    ? const Icon(
                        Icons.check_circle_rounded,
                        color: RealmeColors.yellowDeep,
                      )
                    : null,
                onTap: () {
                  onSelected(action);
                  Navigator.of(context).pop();
                },
              );
            }),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

class _SidePill extends StatelessWidget {
  const _SidePill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: selected ? RealmeColors.yellow : Colors.transparent,
            borderRadius: BorderRadius.circular(14),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected
                  ? RealmeColors.lightText
                  : (isDark
                      ? RealmeColors.darkSubtext
                      : RealmeColors.lightSubtext),
            ),
          ),
        ),
      ),
    );
  }
}

class _GestureTile extends StatelessWidget {
  const _GestureTile({
    required this.gesture,
    required this.description,
    required this.current,
    required this.onTap,
  });

  final String gesture;
  final String description;
  final TouchAction current;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final subtext =
        isDark ? RealmeColors.darkSubtext : RealmeColors.lightSubtext;

    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    gesture,
                    style: const TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    description,
                    style: TextStyle(fontSize: 12, color: subtext),
                  ),
                ],
              ),
            ),
            Text(
              current.label,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: RealmeColors.yellowDeep,
              ),
            ),
            const SizedBox(width: 4),
            Icon(Icons.chevron_right_rounded, color: subtext),
          ],
        ),
      ),
    );
  }
}
