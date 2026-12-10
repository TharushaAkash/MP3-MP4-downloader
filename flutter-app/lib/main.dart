import 'dart:io';
import 'package:flutter/material.dart';
import 'services/desktop_bridge.dart';
import 'state/app_controller.dart';
import 'ui/app_theme.dart';
import 'ui/splash_screen.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  final incomingPayload = DesktopBridge.parseIncomingArgPayload(args);
  if (!Platform.isAndroid && !Platform.isIOS && incomingPayload != null) {
    final forwarded = await DesktopBridge.forwardToRunningInstance(incomingPayload);
    if (forwarded) {
      exit(0);
    }
  }

  runApp(VeloGrabApp(initialIncomingUrl: incomingPayload?.toWireString()));
}

class VeloGrabApp extends StatefulWidget {
  final String? initialIncomingUrl;

  const VeloGrabApp({super.key, this.initialIncomingUrl});

  @override
  State<VeloGrabApp> createState() => _VeloGrabAppState();
}

class _VeloGrabAppState extends State<VeloGrabApp> {
  late final AppController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AppController()..init(initialUrl: widget.initialIncomingUrl);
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
        return MaterialApp(
          title: 'VeloGrab — MP3 & MP4 Downloader',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.darkTheme(_controller.accentPreset),
          home: SplashScreen(controller: _controller),
        );
      },
    );
  }
}
