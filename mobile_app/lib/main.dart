
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'models/detected_object.dart';
import 'models/vision_command.dart';

import 'services/phone_camera_service.dart';
import 'services/speech_service.dart';
import 'services/vision_pipeline.dart';
import 'services/voice_command_parser.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const EyeConApp());
}

class EyeConApp extends StatelessWidget {
  const EyeConApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'EyeCon AI-Vision',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: Colors.blue,
      ),
      home: const AiVisionScreen(),
    );
  }
}

class AiVisionScreen extends StatefulWidget {
  const AiVisionScreen({super.key});

  @override
  State<AiVisionScreen> createState() => _AiVisionScreenState();
}

class _AiVisionScreenState extends State<AiVisionScreen> {
  // SERVICES
  final VisionPipeline _pipeline = VisionPipeline();
  final PhoneCameraService _cameraService = PhoneCameraService();
  final SpeechService _speechService = SpeechService();
  final VoiceCommandParser _commandParser = VoiceCommandParser();

  // IMAGE
  Uint8List? _selectedImageBytes;

  // RESULTS
  String _result = 'EyeCon AI-Vision hazır.';
  String _spokenCommand = '';

  // STATES
  bool _isProcessing = false;
  bool _isListening = false;
  bool _commandHandled = false;

  // --------------------------------------------------
  // AUTOMATIC CAMERA CAPTURE
  // --------------------------------------------------

  Future<Uint8List?> _captureImage() async {
    final bytes = await _cameraService.captureImage();

    if (!mounted) return null;

    setState(() {
      _selectedImageBytes = bytes;
    });

    return bytes;
  }

  // --------------------------------------------------
  // AI-VISION PROCESSING
  // --------------------------------------------------

  Future<void> _process(
    String operation, {
    String? targetClass,
  }) async {
    if (_isProcessing || !mounted) return;

    setState(() {
      _isProcessing = true;
      _result = 'Kameradan görüntü alınıyor...';
    });

    try {
      // Automatically capture image.
      final bytes = await _captureImage();

      if (bytes == null) {
        if (mounted) {
          setState(() {
            _result = 'Görüntü alınamadı.';
          });
        }
        return;
      }

      if (!mounted) return;

      setState(() {
        _result = 'AI-Vision görüntüyü analiz ediyor...';
      });

      String output;

      if (operation == 'ocr') {
        // TEXT RECOGNITION
        final text = await _pipeline.readText(bytes);

        output = text.trim().isEmpty
            ? 'Metin algılanamadı.'
            : text;

      } else if (operation == 'detect') {
        // OBJECT DETECTION
        final objects = await _pipeline.detectObjects(bytes);

        output = _formatObjects(objects);

      } else if (operation == 'find') {
        // FIND MY ITEM
        final target = targetClass?.trim().toLowerCase();

        if (target == null || target.isEmpty) {
          throw ArgumentError(
            'Aranacak nesne belirtilmedi.',
          );
        }

        final item = await _pipeline.findItem(
          bytes,
          target,
        );

        if (item == null) {
          output = '$target algılanamadı.';
        } else {
          final confidence =
              (item.confidence * 100).toStringAsFixed(1);

          output = '$target bulundu!\n'
              'Konum: ${item.directionLabel}\n'
              'Güven: $confidence%';
        }

      } else {
        throw ArgumentError(
          'Unknown operation: $operation',
        );
      }

      if (!mounted) return;

      setState(() {
        _result = output;
      });
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _result = 'AI-Vision hatası: $error';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isProcessing = false;
        });
      }
    }
  }

  // --------------------------------------------------
  // OBJECT DETECTION RESULT FORMATTING
  // --------------------------------------------------

  String _formatObjects(List<DetectedObject> objects) {
    if (objects.isEmpty) {
      return 'Nesne algılanamadı.';
    }

    return objects.map((object) {
      final confidence =
          (object.confidence * 100).toStringAsFixed(1);

      return '${object.className} - '
          '$confidence% - '
          '${object.directionLabel}';
    }).join('\n');
  }

  // --------------------------------------------------
  // VOICE COMMAND START
  // --------------------------------------------------

 

Future<void> _startVoiceCommand() async {
  if (_isProcessing || _isListening) return;

  _commandHandled = false;

  setState(() {
    _isListening = true;
    _spokenCommand = '';
    _result = 'Listening... Speak now.';
  });

  try {
    await _speechService.startListening(
      onResult: (spokenText) {
        if (!mounted || _commandHandled) return;

        _commandHandled = true;

        _handleVoiceCommand(spokenText);
      },
      onListeningEnd: (reason) {
        if (!mounted || _commandHandled) return;

        setState(() {
          _isListening = false;
          _result = reason;
        });
      },
    );
  } catch (error) {
    if (!mounted) return;

    setState(() {
      _isListening = false;
      _result = 'Voice error: $error';
    });
  }
}



  // --------------------------------------------------
  // VOICE COMMAND HANDLING
  // --------------------------------------------------

  Future<void> _handleVoiceCommand(
    String spokenText,
  ) async {
    if (!mounted) return;

    setState(() {
      _spokenCommand = spokenText;
      _isListening = false;
      _result = 'Komut işleniyor...';
    });

    try {
      await _speechService.stopListening();

      if (!mounted) return;

      final command = _commandParser.parse(spokenText);

      switch (command.action) {
        case VisionAction.findItem:
          final target = command.targetClass;

          if (target == null || target.isEmpty) {
            setState(() {
              _result = 'Aranacak nesne anlaşılamadı.';
            });
            return;
          }

          await _process(
            'find',
            targetClass: target,
          );
          break;

        case VisionAction.readText:
          await _process('ocr');
          break;

        case VisionAction.detectObjects:
          await _process('detect');
          break;

        case VisionAction.describeScene:
          setState(() {
            _result =
                'Scene description is not available yet.';
          });
          break;

        case VisionAction.unknown:
          setState(() {
            _result =
                'Command not recognized: $spokenText';
          });
          break;
      }
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _result = 'Voice command error: $error';
      });
    }
  }

  // --------------------------------------------------
  // STOP VOICE COMMAND
  // --------------------------------------------------

  Future<void> _stopVoiceCommand() async {
    _commandHandled = true;

    try {
      await _speechService.stopListening();

      if (!mounted) return;

      setState(() {
        _isListening = false;
        _result = 'Listening stopped.';
      });
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _isListening = false;
        _result = 'Stop listening error: $error';
      });
    }
  }

  // --------------------------------------------------
  // CLEANUP
  // --------------------------------------------------

  @override
  void dispose() {
    _speechService.dispose();
    _pipeline.dispose();
    _cameraService.dispose();

    super.dispose();
  }

  // --------------------------------------------------
  // USER INTERFACE
  // --------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('EyeCon AI-Vision'),
      ),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: ListView(
          children: [
            const Text(
              'AI-Vision',
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.bold,
              ),
            ),

            const SizedBox(height: 20),

            // VOICE COMMAND BUTTON
            FilledButton.icon(
              onPressed: _isProcessing
                  ? null
                  : _isListening
                      ? _stopVoiceCommand
                      : _startVoiceCommand,
              icon: Icon(
                _isListening
                    ? Icons.stop
                    : Icons.mic,
              ),
              label: Text(
                _isListening
                    ? 'Stop Listening'
                    : 'Start Voice Command',
              ),
            ),

            const SizedBox(height: 12),

            if (_spokenCommand.isNotEmpty)
              Text(
                'Last command: $_spokenCommand',
                style: const TextStyle(
                  fontSize: 15,
                ),
              ),

            const SizedBox(height: 24),

            const Divider(),

            const SizedBox(height: 12),

            const Text(
              'Manual AI-Vision Controls',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),

            const SizedBox(height: 16),

            // OBJECT DETECTION
            FilledButton.icon(
              onPressed: (_isProcessing || _isListening)
                  ? null
                  : () => _process('detect'),
              icon: const Icon(Icons.visibility),
              label: const Text('Detect Objects'),
            ),

            const SizedBox(height: 12),

            // OCR
            FilledButton.icon(
              onPressed: (_isProcessing || _isListening)
                  ? null
                  : () => _process('ocr'),
              icon: const Icon(Icons.text_fields),
              label: const Text('Read Text'),
            ),

            const SizedBox(height: 12),

            const Text(
              'Find My Item is activated by voice command.',
              style: TextStyle(fontSize: 14),
            ),

            const SizedBox(height: 20),

            // AUTOMATICALLY CAPTURED IMAGE
            if (_selectedImageBytes != null)
              Image.memory(
                _selectedImageBytes!,
                height: 250,
                fit: BoxFit.contain,
              ),

            const SizedBox(height: 20),

            if (_isProcessing)
              const Center(
                child: CircularProgressIndicator(),
              ),

            const SizedBox(height: 20),

            const Text(
              'AI-Vision Result',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),

            const SizedBox(height: 8),

            SelectableText(
              _result,
              style: const TextStyle(fontSize: 16),
            ),
          ],
        ),
      ),
    );
  }
}
