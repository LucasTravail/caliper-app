// The "CAO par IA" screen of the app, compiled for the browser, for the bench: the same code as on the phone.
import 'dart:convert';
import 'dart:js_interop';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:web/web.dart' as web;

import 'package:caliper_app/ai/cad_client.dart';
import 'package:caliper_app/ble/caliper_client.dart';
import 'package:caliper_app/main.dart' show caliperTheme;
import 'package:caliper_app/models/box_project.dart';
import 'package:caliper_app/models/cad_files.dart';
import 'package:caliper_app/ui/cad_page.dart';
import 'package:caliper_app/ui/gear_widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  CadFiles.testMemory = {}; // no file system in a browser
  gearViewerBackgroundFrom = 1 << 30; // no isolates in a browser: a big part is prepared like a small one
  // ?view=<try>: only the 3D view of that try, its camera tied to the other side's
  final view = Uri.base.queryParameters['view'];
  final path = view == null ? '/api/app' : '/api/view/$view';
  final j = jsonDecode(utf8.decode((await http.get(Uri.base.resolve(path))).bodyBytes))
      as Map<String, dynamic>;
  ViewLink? link;
  if (view != null) {
    link = ViewLink();
    final channel = web.BroadcastChannel('bench-view');
    link.send = (c) => channel.postMessage(jsonEncode(c).toJS);
    channel.onmessage = ((web.MessageEvent e) {
      link!.incoming.value = [
        for (final v in jsonDecode((e.data as JSString).toDart) as List) (v as num).toDouble()
      ];
    }).toJS;
  }

  BoxProject? project;
  final p = j['project'] as Map<String, dynamic>?;
  if (p != null) {
    final r = CadResult.fromJson(p['result'] as Map<String, dynamic>);
    final id = 'bench-${DateTime.now().millisecondsSinceEpoch}';
    if (r.stl != null) CadFiles.testMemory![id] = (stl: r.stl!, step: r.step ?? r.stl!);
    project = BoxProject(
      id: id,
      name: (p['name'] ?? '').toString(),
      updatedAt: DateTime.now(),
      history: [for (final h in p['history'] as List) Map<String, dynamic>.from(h as Map)],
      log: [for (final l in p['log'] as List) Map<String, dynamic>.from(l as Map)],
      model: 'cad',
      cadCode: r.code,
      partNames: r.partNames,
      partTris: r.partTris,
      colors: r.colors,
      partRef: r.partRef,
    );
  }

  runApp(MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: caliperTheme(),
    home: CadPage(
      client: CaliperClient(),
      viewOnly: view != null,
      viewLink: link,
      project: project,
      draft: project == null ? j['draft'] as String? : null,
      draftPhotos: project == null
          ? [for (final s in (j['photos'] as List? ?? const [])) base64Decode(s as String)]
          : const [],
    ),
  ));
}
