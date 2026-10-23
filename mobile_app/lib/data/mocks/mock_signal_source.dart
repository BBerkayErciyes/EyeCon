import '../../domain/ports/signal_source_port.dart';
import 'scenario.dart';
import 'scenario_engine.dart';

class MockSignalSource implements SignalSourcePort {
  final ScenarioEngine _engine;
  final Scenario Function() _selected;

  MockSignalSource(this._engine, {required Scenario Function() selected})
      : _selected = selected;

  @override
  String get label => 'Senaryo: ${_selected().name}';

  @override
  Future<void> get finished => _engine.finished;

  @override
  Future<void> start() => _engine.play(_selected());

  @override
  Future<void> stop() async => _engine.stop();
}
