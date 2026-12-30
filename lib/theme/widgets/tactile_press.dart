/// Subtle iOS-feel tactile press scale animation with reduced-motion support.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_motion.dart';

class TactilePress extends StatefulWidget {
  const TactilePress({
    super.key,
    required this.child,
    this.scale = 0.97,
    this.enableHaptic = false,
  });

  final Widget child;
  final double scale;
  final bool enableHaptic;

  @override
  State<TactilePress> createState() => _TactilePressState();
}

class _TactilePressState extends State<TactilePress> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (!mounted || _pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final disableMotion = MediaQuery.disableAnimationsOf(context);
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) {
        _setPressed(true);
        if (widget.enableHaptic) {
          HapticFeedback.selectionClick();
        }
      },
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: AnimatedScale(
        scale: _pressed && !disableMotion ? widget.scale : 1.0,
        duration: disableMotion ? Duration.zero : const Duration(milliseconds: 120),
        curve: AppMotion.easeOut,
        child: widget.child,
      ),
    );
  }
}
