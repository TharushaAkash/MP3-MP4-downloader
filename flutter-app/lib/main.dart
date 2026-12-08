import 'package:flutter/material.dart';
import 'state/app_controller.dart';
import 'ui/app_theme.dart';
import 'ui/splash_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const VeloGrabApp());
}

class VeloGrabApp extends StatefulWidget {
  const VeloGrabApp({super.key});

  @override
  State<VeloGrabApp> createState() => _VeloGrabAppState();
}

class _VeloGrabAppState extends State<VeloGrabApp> {
  late final AppController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AppController()..init();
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
