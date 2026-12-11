// Yomara ERP — démarrage rapide et hors ligne de l'application web.
//
// L'interface (main.dart.js, moteur d'affichage, polices…) est gardée par version dans le cache du navigateur
// et servie aussitôt à l'ouverture, même avec une connexion lente. Quand le serveur passe à une nouvelle version,
// elle est téléchargée en arrière-plan pendant que l'on travaille, puis utilisée au rechargement suivant :
// l'écran de chargement n'attend plus le téléchargement de plusieurs mégaoctets.
// Les appels /api ne passent jamais par ce cache (les données hors ligne vivent dans IndexedDB).
const PREFIX = 'yomara-erp-v-';
const META = 'yomara-erp-meta';
const CORE = [
  './', 'index.html', 'flutter_bootstrap.js', 'main.dart.js', 'manifest.json', 'favicon.png',
  'assets/AssetManifest.bin.json', 'assets/FontManifest.json', 'assets/fonts/MaterialIcons-Regular.otf',
  'canvaskit/canvaskit.js', 'canvaskit/canvaskit.wasm', 'canvaskit/chromium/canvaskit.js', 'canvaskit/chromium/canvaskit.wasm',
];

const scopeUrl = (p) => new URL(p, self.registration.scope).href;
const pingUrl = () => new URL('../api/ping', self.registration.scope).href;

async function getMeta() {
  const r = await (await caches.open(META)).match('current');
  return r ? r.json() : null; // { version, cache }
}

async function setMeta(m) {
  await (await caches.open(META)).put('current', new Response(JSON.stringify(m), { headers: { 'Content-Type': 'application/json' } }));
}

async function serverVersion() {
  const r = await fetch(pingUrl(), { cache: 'no-store', headers: { Accept: 'application/json' } });
  if (!r.ok) throw new Error('ping');
  return String((await r.json()).version || '');
}

self.addEventListener('install', (e) => {
  self.skipWaiting();
  e.waitUntil((async () => {
    // Première visite : le cache porte le nom de la version servie ; il se remplit au fil du chargement
    if (!(await getMeta())) {
      try {
        const v = await serverVersion();
        if (v) await setMeta({ version: v, cache: PREFIX + v });
      } catch (_) {}
    }
  })());
});

self.addEventListener('activate', (e) => {
  e.waitUntil((async () => {
    const m = await getMeta();
    for (const k of await caches.keys()) {
      if (k !== META && (!m || k !== m.cache)) await caches.delete(k); // anciennes versions et ancien cache unique
    }
    await self.clients.claim();
  })());
});

let preparing = null;

/** Télécharge toute l'interface d'une version dans un cache neuf, puis en fait la version courante. */
function prepare(version) {
  if (preparing && preparing.version === version) return preparing.promise;
  const promise = (async () => {
    const m = await getMeta();
    if (m && m.version === version) return true;
    const name = PREFIX + version;
    const c = await caches.open(name);
    const get = async (p) => {
      const u = scopeUrl(p);
      // no-cache : revalidé auprès du serveur (rien n'est retéléchargé si le fichier n'a pas changé)
      const r = await fetch(u, { cache: 'no-cache' });
      if (!r.ok) throw new Error(p + ' ' + r.status);
      await c.put(u, r.clone());
      return r;
    };
    try {
      await get('index.html');
      // Polices déclarées par l'application
      const fm = await get('assets/FontManifest.json');
      const fonts = [];
      try {
        for (const f of await fm.json()) for (const a of f.fonts || []) fonts.push('assets/' + a.asset);
      } catch (_) {}
      const old = m ? await caches.open(m.cache) : null;
      for (const p of CORE.concat(fonts)) {
        if (p === 'index.html' || p === 'assets/FontManifest.json') continue;
        // Moteur d'affichage : seule la variante déjà utilisée par ce navigateur (présente dans l'ancien cache) est
        // revérifiée — presque toujours inchangée, donc sans nouveau téléchargement ; les autres viennent à la demande
        if (p.startsWith('canvaskit/') && !(old && (await old.match(scopeUrl(p))))) continue;
        try { await get(p); } catch (err) { if (p === 'main.dart.js' || p === 'flutter_bootstrap.js') throw err; }
      }
      // « ./ » (page d'accueil de l'application) : même contenu que index.html
      const idx = await c.match(scopeUrl('index.html'));
      if (idx) await c.put(scopeUrl('./'), idx.clone());
      await setMeta({ version, cache: name });
      for (const k of await caches.keys()) if (k !== META && k !== name) await caches.delete(k);
      return true;
    } catch (_) {
      await caches.delete(name);
      return false;
    } finally {
      preparing = null;
    }
  })();
  preparing = { version, promise };
  return promise;
}

// Vérification en arrière-plan après chaque ouverture (au plus une fois par minute)
let lastCheck = 0;
async function checkInBackground() {
  if (Date.now() - lastCheck < 60000) return;
  lastCheck = Date.now();
  try {
    const v = await serverVersion();
    const m = await getMeta();
    if (v && (!m || m.version !== v)) await prepare(v);
  } catch (_) {}
}

self.addEventListener('message', (e) => {
  const d = e.data || {};
  if (d.type === 'yomara-prepare' && d.version) {
    prepare(String(d.version)).then((ok) => e.ports[0] && e.ports[0].postMessage({ ok }));
  }
});

self.addEventListener('fetch', (e) => {
  const url = new URL(e.request.url);
  if (e.request.method !== 'GET' || url.origin !== self.location.origin || !url.href.startsWith(self.registration.scope)) return;
  if (url.pathname.includes('/api/')) return;
  const nav = e.request.mode === 'navigate';
  e.respondWith((async () => {
    const m = await getMeta();
    const c = m ? await caches.open(m.cache) : null;
    // Page de l'application (quels que soient les paramètres ?ecran=…) : index.html de la version courante
    const key = nav ? scopeUrl('index.html') : url.href;
    const hit = c ? await c.match(key, { ignoreSearch: nav }) : null;
    if (nav) e.waitUntil(checkInBackground());
    if (hit) return hit;
    try {
      const res = await fetch(e.request);
      if (res.ok && c && res.type === 'basic') {
        const copy = res.clone();
        e.waitUntil(c.put(nav ? key : e.request, copy));
      }
      return res;
    } catch (err) {
      const any = await caches.match(key, { ignoreSearch: true });
      if (any) return any;
      throw err;
    }
  })());
});
