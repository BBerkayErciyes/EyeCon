import 'package:flutter/services.dart';

import 'scenario.dart';

abstract class FrameImageSource {
  Future<Uint8List> load(ScenarioImage image);
}

class AssetFrameImageSource implements FrameImageSource {
  static const Map<ScenarioImage, String> _assets = {
    ScenarioImage.scene: 'assets/benchmark/bus_640x480.jpg',
    ScenarioImage.blank: 'assets/benchmark/blank_640x480.jpg',
  };

  final AssetBundle _bundle;

  AssetFrameImageSource({AssetBundle? bundle}) : _bundle = bundle ?? rootBundle;

  @override
  Future<Uint8List> load(ScenarioImage image) async {
    final data = await _bundle.load(_assets[image]!);

    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }
}

/// Testler için sabit baytlar.
class MemoryFrameImageSource implements FrameImageSource {
  final Map<ScenarioImage, Uint8List> images;

  MemoryFrameImageSource(this.images);

  @override
  Future<Uint8List> load(ScenarioImage image) async => images[image]!;
}
