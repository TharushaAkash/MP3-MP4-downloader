import 'dart:io';
import 'package:flutter/services.dart';

/// Bridge to the native Windows System Tray icon (`Shell_NotifyIconW`) in `flutter_window.cpp`.
/// Safe no-op on Android, iOS, macOS, and Linux.
class DesktopTrayService {
  static const _channel = MethodChannel('com.tharusha.mediadownloader/desktop_tray');
  static bool _initialized = false;
  static void Function(int tabIndex)? _onNavigate;

  static void init({required void Function(int tabIndex) onNavigate}) {
    _onNavigate = onNavigate;
    if (!Platform.isWindows || _initialized) return;
    _initialized = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onTrayNavigate' && call.arguments is int) {
        _onNavigate?.call(call.arguments as int);
      }
      return null;
    });
  }

  static Future<void> showWindow() async {
    if (!Platform.isWindows) return;
    try {
      await _channel.invokeMethod<bool>('showWindow');
    } catch (_) {}
  }

  static Future<void> hideToTray() async {
    if (!Platform.isWindows) return;
    try {
      await _channel.invokeMethod<bool>('hideToTray');
    } catch (_) {}
  }

  static Future<void> exitApp() async {
    if (!Platform.isWindows) return;
    try {
      await _channel.invokeMethod<bool>('exitApp');
    } catch (_) {}
  }

  static Future<void> updateTooltip(String tooltip) async {
    if (!Platform.isWindows || tooltip.trim().isEmpty) return;
    try {
      await _channel.invokeMethod<bool>('updateTooltip', tooltip.trim());
    } catch (_) {}
  }
}
