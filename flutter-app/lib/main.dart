import 'dart:io';
import 'package:flutter/material.dart';
import 'l10n/app_strings.dart';
import 'services/desktop_bridge.dart';
import 'state/app_controller.dart';
import 'ui/app_theme.dart';
import 'ui/splash_screen.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  final incomingShareFiles = DesktopBridge.parseIncomingShareFiles(args);
  if (!Platform.isAndroid && !Platform.isIOS && incomingShareFiles.isNotEmpty) {
    final forwarded = await DesktopBridge.forwardShareFilesToRunningInstance(incomingShareFiles);
    if (forwarded) {
      exit(0);
    }
  }

  final incomingPayload = DesktopBridge.parseIncomingArgPayload(args);
  if (!Platform.isAndroid && !Platform.isIOS && incomingPayload != null) {
    final forwarded = await DesktopBridge.forwardToRunningInstance(incomingPayload);
    if (forwarded) {
      exit(0);
    }
  }

  runApp(VeloGrabApp(
    initialIncomingUrl: incomingPayload?.toWireString(),
    initialShareFiles: incomingShareFiles,
  ));
}

class VeloGrabApp extends StatefulWidget {
  final String? initialIncomingUrl;
  final List<String> initialShareFiles;

  const VeloGrabApp({
    super.key,
    this.initialIncomingUrl,
    this.initialShareFiles = const [],
  });

  @override
  State<VeloGrabApp> createState() => _VeloGrabAppState();
}

class _VeloGrabAppState extends State<VeloGrabApp> {
  late final AppController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AppController()
      ..init(
        initialUrl: widget.initialIncomingUrl,
        initialShareFiles: widget.initialShareFiles,
      );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final platformBrightness = MediaQuery.platformBrightnessOf(context);
        final effectiveBrightness = _controller.themeMode == ThemeMode.system
            ? platformBrightness
            : (_controller.themeMode == ThemeMode.light ? Brightness.light : Brightness.dark);
        AppTheme.setBrightness(effectiveBrightness);
        AppStrings.setLanguage(_controller.appLanguage);

        return MaterialApp(
          title: 'VeloGrab — MP3 & MP4 Downloader',
          debugShowCheckedModeBanner: false,
          themeMode: _controller.themeMode,
          theme: AppTheme.lightTheme(_controller.accentPreset),
          darkTheme: AppTheme.darkTheme(_controller.accentPreset),
          home: SplashScreen(controller: _controller),
        );
      },
    );
  }
}
