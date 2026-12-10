import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../state/app_controller.dart';
import 'app_theme.dart';

enum VaultPinMode { setup, unlock, change }

/// Shows a sleek glassmorphic PIN dialog for setting up, unlocking, or changing
/// the VeloGrab Private Vault PIN (4–6 digits). Returns true on success.
Future<bool> showVaultPinDialog(
  BuildContext context, {
  required VaultPinMode mode,
  required AppController controller,
}) async {
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => _VaultPinDialog(mode: mode, controller: controller),
  );
  return result == true;
}

class _VaultPinDialog extends StatefulWidget {
  final VaultPinMode mode;
  final AppController controller;

  const _VaultPinDialog({required this.mode, required this.controller});

  @override
  State<_VaultPinDialog> createState() => _VaultPinDialogState();
}

class _VaultPinDialogState extends State<_VaultPinDialog> {
  final FocusNode _focusNode = FocusNode();
  String _entered = '';
  String _firstPin = '';
  String _verifiedCurrentPin = '';
  String? _error;

  // Step flow:
  // unlock -> 0: enter pin
  // setup  -> 0: create pin, 1: confirm pin
  // change -> 0: verify current pin, 1: create new pin, 2: confirm new pin
  int _step = 0;

  bool _biometricBusy = false;

  bool get _canBiometric =>
      widget.mode == VaultPinMode.unlock &&
      widget.controller.biometricAvailable &&
      widget.controller.biometricVaultEnabled;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focusNode.requestFocus();
      if (_canBiometric) {
        _triggerBiometricUnlock();
      }
    });
  }

  Future<void> _triggerBiometricUnlock() async {
    if (_biometricBusy || !_canBiometric) return;
    setState(() {
      _biometricBusy = true;
      _error = null;
    });
    final ok = await widget.controller.unlockVaultWithBiometrics();
    if (!mounted) return;
    setState(() => _biometricBusy = false);
    if (ok) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  String get _title {
    switch (widget.mode) {
      case VaultPinMode.unlock:
        return 'Unlock Private Vault';
      case VaultPinMode.setup:
        return _step == 0 ? 'Create Vault PIN' : 'Confirm Vault PIN';
      case VaultPinMode.change:
        if (_step == 0) return 'Verify Current PIN';
        if (_step == 1) return 'Create New PIN';
        return 'Confirm New PIN';
    }
  }

  String get _subtitle {
    switch (widget.mode) {
      case VaultPinMode.unlock:
        return 'Enter your 4–6 digit Private Vault PIN';
      case VaultPinMode.setup:
        return _step == 0
            ? 'Choose a 4–6 digit PIN to hide private downloads'
            : 'Re-enter your PIN to confirm';
      case VaultPinMode.change:
        if (_step == 0) return 'Enter your existing Private Vault PIN';
        if (_step == 1) return 'Choose a new 4–6 digit PIN';
        return 'Re-enter your new PIN to confirm';
    }
  }

  void _addDigit(String d) {
    if (_entered.length >= 6) return;
    setState(() {
      _error = null;
      _entered += d;
    });
    // Auto-submit on exact 4+ match when unlocking for zero-friction UX
    if (widget.mode == VaultPinMode.unlock &&
        _entered.length >= 4 &&
        widget.controller.verifyVaultPin(_entered)) {
      _submit();
    }
  }

  void _backspace() {
    if (_entered.isEmpty) return;
    setState(() {
      _error = null;
      _entered = _entered.substring(0, _entered.length - 1);
    });
  }

  Future<void> _submit() async {
    if (_entered.length < 4) {
      setState(() => _error = 'Enter at least 4 digits');
      return;
    }

    if (widget.mode == VaultPinMode.unlock) {
      if (widget.controller.unlockVault(_entered)) {
        if (mounted) Navigator.of(context).pop(true);
      } else {
        setState(() {
          _error = 'Incorrect PIN — try again';
          _entered = '';
        });
      }
      return;
    }

    if (widget.mode == VaultPinMode.setup) {
      if (_step == 0) {
        setState(() {
          _firstPin = _entered;
          _entered = '';
          _error = null;
          _step = 1;
        });
      } else {
        if (_entered != _firstPin) {
          setState(() {
            _error = 'PINs do not match — start again';
            _firstPin = '';
            _entered = '';
            _step = 0;
          });
          return;
        }
        await widget.controller.setVaultPin(_entered);
        if (mounted) Navigator.of(context).pop(true);
      }
      return;
    }

    // Change PIN flow
    if (_step == 0) {
      if (!widget.controller.verifyVaultPin(_entered)) {
        setState(() {
          _error = 'Current PIN is incorrect';
          _entered = '';
        });
        return;
      }
      setState(() {
        _verifiedCurrentPin = _entered;
        _entered = '';
        _error = null;
        _step = 1;
      });
    } else if (_step == 1) {
      setState(() {
        _firstPin = _entered;
        _entered = '';
        _error = null;
        _step = 2;
      });
    } else {
      if (_entered != _firstPin) {
        setState(() {
          _error = 'New PINs do not match — re-enter';
          _firstPin = '';
          _entered = '';
          _step = 1;
        });
        return;
      }
      final ok = await widget.controller.changeVaultPin(_verifiedCurrentPin, _entered);
      if (ok && mounted) {
        Navigator.of(context).pop(true);
      }
    }
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.backspace) {
      _backspace();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      _submit();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      Navigator.of(context).pop(false);
      return KeyEventResult.handled;
    }
    final char = event.character;
    if (char != null && RegExp(r'^[0-9]$').hasMatch(char)) {
      _addDigit(char);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    const vaultAccent = Color(0xFFA855F7);
    final totalDots = _entered.length > 4 ? _entered.length : 4;

    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: _handleKey,
      child: Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: GlassCard(
            padding: const EdgeInsets.all(22),
            radius: 26,
            borderColor: vaultAccent.withValues(alpha: 0.45),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Header
                Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFF8B5CF6), Color(0xFFEC4899)],
                        ),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.shield_rounded, size: 20, color: Colors.white),
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _title,
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                          ),
                          Text(
                            _subtitle,
                            style: const TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(false),
                      icon: const Icon(Icons.close_rounded, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
                const SizedBox(height: 20),

                // PIN Dots Indicator
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(totalDots, (i) {
                    final filled = i < _entered.length;
                    return AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      margin: const EdgeInsets.symmetric(horizontal: 7),
                      width: filled ? 15 : 13,
                      height: filled ? 15 : 13,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: filled ? vaultAccent : Colors.white.withValues(alpha: 0.10),
                        border: Border.all(
                          color: filled ? vaultAccent : Colors.white.withValues(alpha: 0.28),
                          width: 1.5,
                        ),
                        boxShadow: filled
                            ? [BoxShadow(color: vaultAccent.withValues(alpha: 0.55), blurRadius: 10)]
                            : null,
                      ),
                    );
                  }),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 18,
                  child: _error != null
                      ? Text(
                          _error!,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.rose,
                          ),
                        )
                      : Text(
                          '${_entered.length}/6 digits',
                          style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                        ),
                ),
                const SizedBox(height: 12),

                // Tactile Numeric Keypad
                Column(
                  children: [
                    for (final row in const [
                      ['1', '2', '3'],
                      ['4', '5', '6'],
                      ['7', '8', '9'],
                    ]) ...[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: row.map((d) => _PinKey(label: d, onTap: () => _addDigit(d))).toList(),
                      ),
                      const SizedBox(height: 8),
                    ],
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _PinKey(
                          icon: Icons.backspace_outlined,
                          onTap: _backspace,
                        ),
                        _PinKey(label: '0', onTap: () => _addDigit('0')),
                        _PinKey(
                          icon: Icons.check_rounded,
                          accent: _entered.length >= 4 ? vaultAccent : null,
                          onTap: _submit,
                        ),
                      ],
                    ),
                    if (_canBiometric) ...[
                      const SizedBox(height: 16),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: _biometricBusy ? null : _triggerBiometricUnlock,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFFE9D5FF),
                            side: BorderSide(color: vaultAccent.withValues(alpha: 0.55)),
                            padding: const EdgeInsets.symmetric(vertical: 11),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          ),
                          icon: const Icon(Icons.fingerprint_rounded, size: 21, color: vaultAccent),
                          label: Text(
                            _biometricBusy ? 'Checking Biometrics...' : 'Unlock with Fingerprint / Face',
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PinKey extends StatelessWidget {
  final String? label;
  final IconData? icon;
  final Color? accent;
  final VoidCallback onTap;

  const _PinKey({
    this.label,
    this.icon,
    this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isAccent = accent != null;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 7),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(99),
        child: Container(
          width: 62,
          height: 52,
          decoration: BoxDecoration(
            color: isAccent ? accent!.withValues(alpha: 0.25) : Colors.white.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isAccent ? accent!.withValues(alpha: 0.70) : Colors.white.withValues(alpha: 0.11),
            ),
          ),
          child: Center(
            child: icon != null
                ? Icon(icon, size: 22, color: isAccent ? Colors.white : AppTheme.textPrimary)
                : Text(
                    label ?? '',
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                  ),
          ),
        ),
      ),
    );
  }
}
