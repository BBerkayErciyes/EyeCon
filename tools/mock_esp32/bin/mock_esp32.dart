import 'dart:convert';
import 'dart:io';

import 'package:mock_esp32/scenario.dart';
import 'package:mock_esp32/server.dart';

const _usage = '''
Usage: dart run bin/mock_esp32.dart [options]
  --port <n>              TCP port (default 8765)
  --scenario <name>       scenario file in scenarios/ (default happy_path)
  --hello-delay-ms <n>    override the scenario's HELLO delay
  --scenarios-dir <dir>   scenario directory (default: <package>/scenarios)
  -h, --help''';

Future<void> main(List<String> args) async {
  var port = 8765;
  var scenarioName = 'happy_path';
  int? helloDelay;
  Directory? dir;

  String value(int i, String flag) {
    if (i + 1 >= args.length) {
      stderr.writeln('Missing value for $flag\n$_usage');
      exit(64);
    }
    return args[i + 1];
  }

  int number(String raw, String flag) {
    final n = int.tryParse(raw);
    if (n == null || n < 0) {
      stderr.writeln('$flag needs a non-negative integer, got "$raw"');
      exit(64);
    }
    return n;
  }

  for (var i = 0; i < args.length; i++) {
    switch (args[i]) {
      case '--port':
        port = number(value(i++, '--port'), '--port');
      case '--scenario':
        scenarioName = value(i++, '--scenario');
      case '--hello-delay-ms':
        helloDelay = number(value(i++, '--hello-delay-ms'), '--hello-delay-ms');
      case '--scenarios-dir':
        dir = Directory(value(i++, '--scenarios-dir'));
      case '-h' || '--help':
        stdout.writeln(_usage);
        return;
      default:
        stderr.writeln('Unknown option ${args[i]}\n$_usage');
        exit(64);
    }
  }

  dir ??= Directory.fromUri(Platform.script.resolve('../scenarios'));

  Scenario scenario;
  try {
    scenario = loadScenario(scenarioName, dir);
  } on ScenarioException catch (e) {
    stderr.writeln(e);
    exit(64);
  }
  if (helloDelay != null) scenario = scenario.copyWith(helloDelayMs: helloDelay);

  final server = MockServer(scenario: scenario, port: port);
  await server.start();

  stdout.writeln(
      'Mock ESP32 ready. Scenario: ${scenario.name} (${scenario.description})');
  stdout.writeln(
      'Listening on 0.0.0.0:${server.boundPort}/ws. App URI candidates:');
  final interfaces =
      await NetworkInterface.list(type: InternetAddressType.IPv4);
  for (final i in interfaces) {
    for (final a in i.addresses.where((a) => !a.isLoopback)) {
      stdout.writeln('  ws://${a.address}:${server.boundPort}/ws   (${i.name})');
    }
  }
  stdout.writeln('  ws://10.0.2.2:${server.boundPort}/ws   (Android emulator)');
  stdout.writeln('');
  stdout.writeln(consoleHelp);

  Future<void> shutdown() async {
    await server.stop();
    exit(0);
  }

  ProcessSignal.sigint.watch().listen((_) => shutdown());

  stdin.transform(utf8.decoder).transform(const LineSplitter()).listen(
    (line) {
      if (line.trim() == 'quit') {
        shutdown();
        return;
      }
      final reply = server.runCommand(line);
      if (reply.isNotEmpty) stdout.writeln(reply);
    },
    onDone: () {}, // stdin closed (e.g. run in background): keep serving
  );
}
