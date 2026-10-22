
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/models/vision_command.dart';
import 'package:mobile_app/services/voice_command_parser.dart';

void main() {
  final parser = VoiceCommandParser();

  test('Find my bottle', () {
    final command = parser.parse('Find my bottle');

    expect(command.action, VisionAction.findItem);
    expect(command.targetClass, 'bottle');
  });

  test('Where is my chair?', () {
    final command = parser.parse('Where is my chair?');

    expect(command.action, VisionAction.findItem);
    expect(command.targetClass, 'chair');
  });

  test('Read this text', () {
    final command = parser.parse('Read this text');

    expect(command.action, VisionAction.readText);
  });

  test('What is in front of me?', () {
    final command = parser.parse('What is in front of me?');

    expect(command.action, VisionAction.detectObjects);
  });

  test('Describe the scene', () {
    final command = parser.parse('Describe the scene');

    expect(command.action, VisionAction.describeScene);
  });

  test('Unsupported object', () {
    final command = parser.parse('Find my keys');

    expect(command.action, VisionAction.unknown);
  });
}
