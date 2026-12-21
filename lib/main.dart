import 'package:material_ui/material_ui.dart';

void main() => runApp(const TfnCompanionApp());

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
      home: const Scaffold(body: Center(child: Text('TFN Companion'))),
    );
  }
}
