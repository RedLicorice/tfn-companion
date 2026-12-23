import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'screens/devices_screen.dart';

// No automatic retries: the user or the board's next event asks again.
void main() => runApp(ProviderScope(retry: (_, _) => null, child: const TfnCompanionApp()));

/// The companion app of the user's TFN OS devices.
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
      home: const DevicesScreen(),
    );
  }
}
