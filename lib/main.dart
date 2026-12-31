import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import 'ai/ai_versions.dart' show DevMode;
import 'ble/caliper_client.dart';
import 'models/jetons.dart' show Jetons;
import 'printer/print_watch.dart';
import 'printer/printer_client.dart';
import 'ui/home_page.dart';
import 'ui/linea_brand.dart';

void main() {
  // on a PC the caliper is reached through the Bluetooth of the PC, relayed by the server (see CaliperClient.bridgeUrl)
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    CaliperClient.bridgeUrl = const String.fromEnvironment('CALIPER_BRIDGE',
        defaultValue: 'ws://127.0.0.1:8765/caliper');
  }
  WidgetsFlutterBinding.ensureInitialized();
  DevMode.load(); // the developer tools show up as soon as it is read
  Jetons.instance.load();
  runApp(const CaliperApp());
}

/// For the test bench on PC, which shows the screens of the app with the same look.
ThemeData caliperTheme() => _theme();

/// The Linea look: black and blue like the label of the caliper, gold for the premium parts; round cards, no heavy shadows.
ThemeData _theme() {
  final scheme =
      ColorScheme.fromSeed(seedColor: kLineaBlue, brightness: Brightness.dark)
          .copyWith(
    primary: kLineaBlue,
    onPrimary: Colors.white,
    primaryContainer: const Color(0xFF0E3566),
    onPrimaryContainer: const Color(0xFFD7E8FF),
    secondary: kLineaLightBlue,
    surface: kLineaBlack,
    surfaceContainerLow: const Color(0xFF14161A),
    surfaceContainer: const Color(0xFF181A1F),
    surfaceContainerHigh: const Color(0xFF1C1F25),
    surfaceContainerHighest: const Color(0xFF262A32),
  );
  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    scaffoldBackgroundColor: const Color(0xFF0B0C0F),
    appBarTheme: const AppBarTheme(
      backgroundColor: Color(0xFF0B0C0F),
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: scheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side:
              BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.4))),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
          minimumSize: const Size(0, 46),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 46),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
    ),
    inputDecorationTheme: InputDecorationTheme(
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
    ),
  );
}

class CaliperApp extends StatefulWidget {
  const CaliperApp({super.key});

  @override
  State<CaliperApp> createState() => _CaliperAppState();
}

class _CaliperAppState extends State<CaliperApp> {
  final CaliperClient _client = CaliperClient();
  final PrinterClient _printer = PrinterClient();
  late final PrintWatch _watch = PrintWatch(_printer);

  @override
  void initState() {
    super.initState();
    // the printer set up before reconnects by itself, without holding the screen
    _printer.connectSaved();
    // a print is followed out of the app too: its progress in a notification, a notification at the end
    _watch.start();
  }

  @override
  void dispose() {
    _watch.dispose();
    _printer.dispose();
    _client.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Caliper',
      debugShowCheckedModeBanner: false,
      theme: _theme(),
      home: HomePage(client: _client, printer: _printer),
    );
  }
}
