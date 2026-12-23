#!/usr/bin/env bash
# Copie les installateurs sous des noms fixes, pour l'adresse permanente
#   https://github.com/<dépôt>/releases/latest/download/<nom fixe>
# qu'utilise la page « Télécharger » du site : la dernière version à mises à jour automatiques est toujours servie.
set -euo pipefail
src="$1"; out="$2"
mkdir -p "$out"
cp "$src"/* "$out"/ 2>/dev/null || true
pick() { ls "$src"/$1 2>/dev/null | head -1 || true; }
copy() { f=$(pick "$1"); [ -n "$f" ] && cp "$f" "$out/$2" && echo "  $2 ← $(basename "$f")" || true; }
copy 'Yomara-ERP-Setup-v*-x64.exe' 'Yomara-ERP-Setup-x64.exe'
copy 'Yomara-ERP-windows-x64-v*.zip' 'Yomara-ERP-windows-x64.zip'
copy 'Yomara-ERP-*-store.msix' 'Yomara-ERP-store.msix'
copy 'Yomara-ERP-macOS-v*.dmg' 'Yomara-ERP-macOS.dmg'
copy 'Yomara-ERP-v*-x86_64.AppImage' 'Yomara-ERP-x86_64.AppImage'
copy 'yomara-erp_*_amd64.deb' 'yomara-erp_amd64.deb'
copy 'Yomara-ERP-linux-x64-v*.tar.gz' 'Yomara-ERP-linux-x64.tar.gz'
