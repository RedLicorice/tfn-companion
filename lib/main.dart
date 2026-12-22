import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'link/pebble_screen.dart';

void main() => runApp(const ProviderScope(child: TfnCompanionApp()));

/// The companion app of the TFN OS pebble.
class TfnCompanionApp extends StatelessWidget {
  const TfnCompanionApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TFN Companion',
      themeMode: ThemeMode.dark,
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal, brightness: Brightness.dark),
      ),
      home: const PebbleScreen(),
    );
  }
}
