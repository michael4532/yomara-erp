#!/usr/bin/env python3
"""Pré-compresse l'interface web (public/app, public/scan, public/office) en .br et .gz.

Le serveur web (règles de public/.htaccess) envoie alors directement la version compressée,
sans recompresser 15 Mo de JavaScript à chaque chargement : ouverture plus rapide, moins de
calcul sur l'hébergement. Usage : python3 tools/precompress_web.py public/app
"""
import gzip
import os
import sys

try:
    import brotli
except ImportError:  # sans le module brotli, seulement .gz
    brotli = None

EXT = ('.js', '.mjs', '.wasm', '.json', '.css')
MIN = 1024

for root in sys.argv[1:] or ['public/app']:
    for d, _, files in os.walk(root):
        for f in files:
            p = os.path.join(d, f)
            if not f.endswith(EXT) or os.path.getsize(p) < MIN:
                continue
            data = open(p, 'rb').read()
            with open(p + '.gz', 'wb') as o:
                o.write(gzip.compress(data, 9, mtime=0))
            if brotli:
                with open(p + '.br', 'wb') as o:
                    o.write(brotli.compress(data, quality=11))
