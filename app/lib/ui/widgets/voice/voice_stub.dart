import 'dart:async';
import 'dart:typed_data';

class VoiceRecorder {
  static bool get supported => false;
  Future<void> start() async => throw UnsupportedError('Enregistrement vocal disponible sur la version web pour le moment.');
  Future<(Uint8List, String, String)?> stop() async => null;
  void cancel() {}
}

class VoicePlayer {
  VoicePlayer(this.url);
  final String url;
  static bool get supported => false;
  final StreamController<(double, double, bool)> _c = StreamController.broadcast();
  Stream<(double, double, bool)> get state => _c.stream;
  Future<void> toggle() async {}
  void seek(double s) {}
  void dispose() => _c.close();
}
