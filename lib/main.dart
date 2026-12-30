import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';

import 'l10n.dart';
import 'drive.dart';
import 'models.dart';
import 'queue.dart';
import 'screens/home.dart';
import 'storage.dart';

Future<void> main() => startApp(DriveStorage.new);

Future<void> startApp(DocumentStorage Function(Settings) storage) async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  await pdfrxFlutterInitialize();
  final base = await getApplicationSupportDirectory();
  final settings = Settings(File(p.join(base.path, 'settings.json')));
  await settings.load();
  final queue = JobQueue(Directory(p.join(base.path, 'jobs')), settings, storage(settings));
  await queue.load();
  runApp(DigitizeApp(queue));
}

class DigitizeApp extends StatelessWidget {
  const DigitizeApp(this.queue, {super.key});
  final JobQueue queue;

  @override
  Widget build(BuildContext context) {
    ThemeData theme(Brightness b) => ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff1f6f5c), brightness: b),
    );
    return MaterialApp(
      title: 'Digitize',
      debugShowCheckedModeBanner: false,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      home: HomeScreen(queue),
    );
  }
}

void showError(BuildContext context, Object error) {
  final text = switch (error) {
    AppError e => e.message,
    SocketException _ => tr('No internet connection.'),
    _ => tr('Error: {0}', [error]),
  };
  showMessage(context, text);
}

void showMessage(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
