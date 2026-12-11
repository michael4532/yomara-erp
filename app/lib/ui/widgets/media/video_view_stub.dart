import 'package:flutter/widgets.dart';

/// Lecteur intégré indisponible : la vidéo s'ouvre dans le lecteur de l'appareil.
bool get inlineVideo => false;

Widget videoView(String url) => const SizedBox.shrink();
