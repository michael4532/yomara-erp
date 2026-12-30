import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

/// Version web : une page intégrée (aperçu d'e-mail, document Office, vidéo) passe au-dessus de l'appli et capte
/// les clics. Quand une fenêtre, un menu ou un autre écran s'ouvre par-dessus, elle les laisse passer : sinon les
/// boutons de la fenêtre placés au-dessus de l'aperçu ne répondaient pas (ex. « Enregistrer et prévenir », la croix).
void guardWebView(BuildContext context, web.HTMLElement e) {
  final top = ModalRoute.of(context)?.isCurrent ?? true;
  e.style.pointerEvents = top ? 'auto' : 'none';
}
