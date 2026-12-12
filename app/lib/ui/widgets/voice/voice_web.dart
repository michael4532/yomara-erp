import 'dart:async';
import 'dart:math' as math;
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/widgets.dart' show Widget;
import 'package:web/web.dart' as web;

/// Enregistrement au micro du navigateur (MediaRecorder), en WebM/Opus ou MP4 selon le navigateur.
class VoiceRecorder {
  VoiceRecorder({String baseUrl = ''});
  static bool get supported => true;

  /// Rien à placer dans l'écran : le navigateur porte le micro.
  Widget? get host => null;
  web.MediaRecorder? _rec;
  web.MediaStream? _stream;
  final List<web.Blob> _chunks = [];
  Completer<void>? _stopped;
  web.AudioContext? _ctx;
  Timer? _lvlT;

  /// Niveau sonore du micro (0 à 1), mis à jour une dizaine de fois par seconde : ondes affichées pendant l'enregistrement.
  final level = ValueNotifier<double>(0);

  Future<void> start() async {
    _stream = await web.window.navigator.mediaDevices.getUserMedia(web.MediaStreamConstraints(audio: true.toJS)).toDart;
    final type = ['audio/mp4;codecs=mp4a.40.2', 'audio/webm;codecs=opus', 'audio/webm', 'audio/mp4', 'audio/ogg'].firstWhere((t) => web.MediaRecorder.isTypeSupported(t), orElse: () => '');
    _rec = type.isEmpty ? web.MediaRecorder(_stream!) : web.MediaRecorder(_stream!, web.MediaRecorderOptions(mimeType: type));
    _chunks.clear();
    _rec!.ondataavailable = ((web.BlobEvent e) {
      if (e.data.size > 0) _chunks.add(e.data);
    }).toJS;
    _stopped = Completer();
    _rec!.onstop = ((web.Event _) => _stopped?.complete()).toJS;
    _rec!.start(250);
    _meter();
  }

  void _meter() {
    try {
      final ctx = web.AudioContext();
      _ctx = ctx;
      final an = ctx.createAnalyser()..fftSize = 512;
      ctx.createMediaStreamSource(_stream!).connect(an);
      final buf = JSUint8Array.withLength(512);
      _lvlT = Timer.periodic(const Duration(milliseconds: 80), (_) {
        an.getByteTimeDomainData(buf);
        final d = buf.toDart;
        var sum = 0.0;
        for (final v in d) {
          final x = (v - 128) / 128;
          sum += x * x;
        }
        level.value = (math.sqrt(sum / d.length) * 3.2).clamp(0.0, 1.0);
      });
    } catch (_) {}
  }

  /// Fin de l'enregistrement : (octets, nom de fichier, type).
  Future<(Uint8List, String, String)?> stop() async {
    final r = _rec;
    if (r == null) return null;
    if (r.state != 'inactive') r.stop();
    await _stopped?.future.timeout(const Duration(seconds: 3), onTimeout: () {});
    _release();
    if (_chunks.isEmpty) return null;
    final mime = r.mimeType.isEmpty ? 'audio/webm' : r.mimeType.split(';').first;
    final blob = web.Blob(_chunks.toJS, web.BlobPropertyBag(type: mime));
    final buf = await blob.arrayBuffer().toDart;
    final ext = mime.contains('mp4') ? 'm4a' : (mime.contains('ogg') ? 'ogg' : 'webm');
    return (buf.toDart.asUint8List(), 'vocal.$ext', mime);
  }

  void cancel() {
    try {
      if (_rec != null && _rec!.state != 'inactive') _rec!.stop();
    } catch (_) {}
    _chunks.clear();
    _release();
  }

  void _release() {
    _lvlT?.cancel();
    _lvlT = null;
    try {
      _ctx?.close();
    } catch (_) {}
    _ctx = null;
    level.value = 0;
    final tracks = _stream?.getTracks().toDart ?? const [];
    for (final t in tracks) {
      t.stop();
    }
    _stream = null;
    _rec = null;
  }
}

/// Lecteur d'un message vocal (élément audio du navigateur).
class VoicePlayer {
  VoicePlayer(this.url) {
    _a = web.HTMLAudioElement()
      ..src = url
      ..preload = 'metadata';
    void emit() => _c.add((_a.currentTime.toDouble(), _a.duration.isNaN || _a.duration.isInfinite ? 0 : _a.duration.toDouble(), !_a.paused));
    _a.ontimeupdate = ((web.Event _) => emit()).toJS;
    _a.onplay = ((web.Event _) => emit()).toJS;
    _a.onpause = ((web.Event _) => emit()).toJS;
    _a.onended = ((web.Event _) => emit()).toJS;
    _a.onloadedmetadata = ((web.Event _) => emit()).toJS;
    _a.onerror = ((web.Event _) => onError?.call()).toJS;
  }

  final String url;
  late final web.HTMLAudioElement _a;

  /// Appelé si le fichier ne peut pas être lu ici.
  void Function()? onError;
  static bool get supported => true;
  final StreamController<(double, double, bool)> _c = StreamController.broadcast();
  Stream<(double, double, bool)> get state => _c.stream;

  Future<void> toggle() async {
    if (_a.paused) {
      await _a.play().toDart;
    } else {
      _a.pause();
    }
  }

  void seek(double s) => _a.currentTime = s;

  void dispose() {
    _a.pause();
    _a.src = '';
    _c.close();
  }
}
