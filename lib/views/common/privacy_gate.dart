/// 隐私保护层：切后台高斯模糊遮罩 + 应用内 PIN 密码锁。
library;

import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../foundation/app_data.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_theme_context.dart';
import '../../theme/app_typography.dart';

class PrivacyGate extends StatefulWidget {
  const PrivacyGate({super.key, required this.child});

  final Widget child;

  @override
  State<PrivacyGate> createState() => _PrivacyGateState();
}

class _PrivacyGateState extends State<PrivacyGate> with WidgetsBindingObserver {
  final TextEditingController _pinController = TextEditingController();
  bool _locked = false;
  bool _obscured = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _locked = AppData.instance.hasAppLockPin;
    AppData.instance.privacyNotifier.addListener(_onPrivacyConfigChanged);
  }

  @override
  void dispose() {
    AppData.instance.privacyNotifier.removeListener(_onPrivacyConfigChanged);
    WidgetsBinding.instance.removeObserver(this);
    _pinController.dispose();
    super.dispose();
  }

  void _onPrivacyConfigChanged() {
    if (!mounted) return;
    if (!AppData.instance.hasAppLockPin && _locked) {
      setState(() {
        _locked = false;
        _errorText = null;
      });
    } else if (!AppData.instance.privacyBlurOnBackground && _obscured) {
      setState(() => _obscured = false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    switch (state) {
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
        if (AppData.instance.privacyBlurOnBackground && !_obscured) {
          setState(() => _obscured = true);
        }
      case AppLifecycleState.paused:
        final shouldBlur = AppData.instance.privacyBlurOnBackground;
        final shouldLock = AppData.instance.hasAppLockPin;
        if ((shouldBlur && !_obscured) || (shouldLock && !_locked)) {
          setState(() {
            if (shouldBlur) _obscured = true;
            if (shouldLock) {
              _locked = true;
              _errorText = null;
              _pinController.clear();
            }
          });
        }
      case AppLifecycleState.resumed:
        if (_obscured) {
          setState(() => _obscured = false);
        }
      case AppLifecycleState.detached:
        break;
    }
  }

  void _tryUnlock() {
    final pin = _pinController.text.trim();
    if (pin.isEmpty) {
      setState(() => _errorText = '请输入解锁密码');
      return;
    }
    if (AppData.instance.verifyAppLockPin(pin)) {
      HapticFeedback.selectionClick();
      setState(() {
        _locked = false;
        _errorText = null;
        _pinController.clear();
      });
    } else {
      HapticFeedback.heavyImpact();
      setState(() {
        _errorText = '密码错误，请重试';
        _pinController.clear();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_locked,
      child: Stack(
        fit: StackFit.expand,
        children: [
        widget.child,
        if (_obscured && !_locked)
          Positioned.fill(
            child: ClipRect(
              key: const Key('privacy-blur-shield'),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                child: ColoredBox(
                  color: context.pageBackground.withValues(alpha: 0.72),
                  child: Center(
                    child: Icon(
                      Icons.visibility_off_outlined,
                      size: 44,
                      color: context.secondaryTextColor,
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (_locked)
          Positioned.fill(
            child: Material(
              key: const Key('privacy-lock-overlay'),
              color: context.pageBackground,
              child: SafeArea(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 320),
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.lg),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 64,
                            height: 64,
                            decoration: BoxDecoration(
                              color: context.colorScheme.primaryContainer,
                              borderRadius: AppRadius.brLg,
                            ),
                            child: Icon(
                              Icons.lock_outline_rounded,
                              size: 32,
                              color: context.colorScheme.onPrimaryContainer,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.md),
                          Text(
                            'Joy Comic 已锁定',
                            style: AppTypography.section(context),
                          ),
                          const SizedBox(height: AppSpacing.xs),
                          Text(
                            '请输入应用锁密码以继续阅读',
                            style: AppTypography.meta(context).copyWith(
                              color: context.secondaryTextColor,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.lg),
                          TextField(
                            key: const Key('privacy-pin-input'),
                            controller: _pinController,
                            obscureText: true,
                            keyboardType: TextInputType.number,
                            textInputAction: TextInputAction.done,
                            onSubmitted: (_) => _tryUnlock(),
                            decoration: InputDecoration(
                              hintText: '输入 4-8 位密码',
                              errorText: _errorText,
                              filled: true,
                              fillColor: context.surfaceColor,
                              border: OutlineInputBorder(
                                borderRadius: AppRadius.brLg,
                                borderSide: BorderSide(
                                  color: context.borderColor,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: AppSpacing.md),
                          SizedBox(
                            width: double.infinity,
                            height: 46,
                            child: FilledButton(
                              key: const Key('privacy-unlock-button'),
                              onPressed: _tryUnlock,
                              style: FilledButton.styleFrom(
                                shape: const StadiumBorder(),
                              ),
                              child: const Text('解锁'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
