import 'package:flutter/material.dart';

import 'ble/caliper_client.dart';
import 'ui/home_page.dart';

void main() {
  runApp(const CaliperApp());
}

class CaliperApp extends StatefulWidget {
  const CaliperApp({super.key});

  @override
  State<CaliperApp> createState() => _CaliperAppState();
}

class _CaliperAppState extends State<CaliperApp> {
  final CaliperClient _client = CaliperClient();

  @override
  void dispose() {
    _client.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Caliper',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF00C7BE), brightness: Brightness.dark),
        useMaterial3: true,
      ),
      home: HomePage(client: _client),
    );
  }
}
