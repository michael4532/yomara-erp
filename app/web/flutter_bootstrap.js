{{flutter_js}}
{{flutter_build_config}}

// Pas de service worker Flutter (obsolète) : il téléchargeait toute l'application à chaque version en concurrence avec
// le chargement de la page, et remplaçait celui de Yomara (offline-sw.js, chargé par index.html) qui sert l'interface
// depuis le cache et prépare les nouvelles versions en arrière-plan.
_flutter.loader.load();
