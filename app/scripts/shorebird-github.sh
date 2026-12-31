#!/usr/bin/env bash
# Yomara ERP — lance sur GitHub la construction Shorebird des logiciels Windows, macOS (DMG) et Linux.
#   ./scripts/shorebird-github.sh version   1.0.2+4  [SORTIE]   → version de base (+ paquet MSIX téléchargé dans SORTIE)
#   ./scripts/shorebird-github.sh correctif 1.0.2+4             → correctif pour cette version
# GitHub compile les sources publiées sur le dépôt michael4532/yomara-erp (branche main).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
. "$ROOT/scripts/shorebird-commun.sh"
MODE="$1"; V="$2"; OUT="${3:-}"; PLATEFORMES="${PLATEFORMES:-windows,macos,linux}"

command -v gh >/dev/null 2>&1 || { command -v brew >/dev/null 2>&1 && brew install gh; }
gh auth status >/dev/null 2>&1 || gh auth login --hostname github.com --git-protocol https --web

echo "GitHub : $MODE $V ($PLATEFORMES)"
AVANT="$(gh run list -R "$SB_REPO" -w shorebird.yml -L 1 --json databaseId -q '.[0].databaseId' 2>/dev/null || true)"
gh workflow run shorebird.yml -R "$SB_REPO" --ref main -f mode="$MODE" -f release_version="$V" -f plateformes="$PLATEFORMES" -f icones_completes="${ICONES:-oui}"
RUN=""
for _ in $(seq 1 30); do
  sleep 5
  RUN="$(gh run list -R "$SB_REPO" -w shorebird.yml -L 1 --json databaseId -q '.[0].databaseId')"
  [ -n "$RUN" ] && [ "$RUN" != "$AVANT" ] && break
done
[ -n "$RUN" ] && [ "$RUN" != "$AVANT" ] || { echo "La construction n'a pas démarré sur GitHub." >&2; exit 1; }
echo "Suivi : https://github.com/$SB_REPO/actions/runs/$RUN (15 à 30 minutes)"
# GitHub manque parfois de machines Mac (« job was not acquired ») : le job en échec est relancé tout seul (2 fois au plus).
# En cas d'échec, on indique quelles plateformes ont réussi : leur correctif est déjà publié.
ok=0
for essai in 1 2 3; do
  if gh run watch "$RUN" -R "$SB_REPO" --exit-status --interval 30 >/dev/null; then ok=1; break; fi
  etat="$(gh run view "$RUN" -R "$SB_REPO" --json jobs -q '.jobs[] | "\(.name)=\(.conclusion)"' 2>/dev/null | tr '\n' ' ')"
  echo "GitHub : $etat"
  [ "$essai" -lt 3 ] || break
  echo "Relance des plateformes en échec (essai $((essai + 1)) sur 3)…"
  gh run rerun "$RUN" -R "$SB_REPO" --failed >/dev/null 2>&1 || break
  sleep 20
done
[ "$ok" = 1 ] || { echo "Échec sur GitHub : voir le lien ci-dessus. Les plateformes marquées « success » ont bien reçu leur correctif." >&2; exit 1; }
if [ "$MODE" = version ] && [ -n "$OUT" ]; then
  mkdir -p "$OUT"
  gh run download "$RUN" -R "$SB_REPO" -n msix -D "$OUT" 2>/dev/null && echo "Paquet Microsoft Store : $(ls "$OUT"/*.msix | head -1)"
  # Tous les logiciels de bureau (TOUT=1) : installateur Windows, DMG Mac, paquets Linux
  if [ "${TOUT:-0}" = 1 ]; then
    for a in windows macos linux; do
      gh run download "$RUN" -R "$SB_REPO" -n "$a" -D "$OUT/$a" 2>/dev/null && echo "Logiciels $a : $OUT/$a" || echo "Pas de fichiers $a sur GitHub."
    done
  fi
fi
echo "GitHub : terminé."
