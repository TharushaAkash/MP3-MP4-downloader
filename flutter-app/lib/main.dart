import 'package:flutter/material.dart';
import 'state/app_controller.dart';
import 'ui/app_theme.dart';
import 'ui/home_shell.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MediaDownloaderApp());
}

class MediaDownloaderApp extends StatefulWidget {
  const MediaDownloaderApp({super.key});

  @override
  State<MediaDownloaderApp> createState() => _MediaDownloaderAppState();
}

class _MediaDownloaderAppState extends State<MediaDownloaderApp> {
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
    return MaterialApp(
      title: 'MP3 & MP4 Downloader',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.darkTheme(),
      home: HomeShell(controller: _controller),
    );
  }
}
