<?php

namespace App\Modules\Documents;

use App\Http\Controllers\Controller;
use App\Models\Role;
use App\Models\User;
use App\Modules\Documents\Models\DocFile;
use App\Modules\Documents\Models\DocShare;
use App\Modules\Documents\Models\DocVersion;
use App\Modules\Documents\Models\Folder;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Storage;

class DocumentsController extends Controller
{
    public function __construct(protected DocumentService $svc) {}

    protected function fail(\DomainException $e)
    {
        return response()->json(['message' => $e->getMessage()], 422);
    }

    protected function file(Request $r, string $id, bool $trashed = false): DocFile
    {
        $f = ($trashed ? DocFile::onlyTrashed() : DocFile::query())->findOrFail($id);
        abort_unless(DocumentAccess::canSeeFile($r->user(), $f) || ($trashed && (int) $f->deleted_by === $r->user()->id), 404);

        return $f;
    }

    public function usage()
    {
        return ['data' => $this->svc->usage(app('tenant'))];
    }

    /** Espace partagé de la société, utilisation par personne et packs d'espace en plus (administrateur des documents). */
    public function storage()
    {
        $c = app('tenant');
        $packs = \App\Models\Module::whereIn('key', array_keys(DocumentService::PACKS))->get()->keyBy('key');

        return ['data' => ['usage' => $this->svc->usage($c), 'people' => $this->svc->people($c), 'hosted' => DocumentService::hosted(),
            'packs' => collect(DocumentService::PACKS)->map(fn ($mb, $k) => ['key' => $k, 'size' => $mb * 1048576, 'active' => $this->svc->packActive($c, $k),
                'price_monthly' => (float) ($packs[$k]->price_monthly ?? 0), 'currency' => $packs[$k]->currency ?? 'XOF'])->values()]];
    }

    public function upload(Request $r)
    {
        $v = $r->validate([
            'file' => 'required|file', 'folder_id' => 'nullable|uuid', 'name' => 'nullable|string|max:200', 'description' => 'nullable|string|max:5000',
            'tags' => 'nullable|string', 'partner_id' => ['nullable', 'uuid', \App\Support\TenantRef::of('partners')], 'employee_id' => ['nullable', 'uuid', \App\Support\TenantRef::of('rh_employees')], 'expires_at' => 'nullable|date',
            'source_type' => 'nullable|string|max:30', 'source_id' => 'nullable|string|max:64',
        ], ['file.required' => 'Choisissez un fichier.', 'file.uploaded' => 'Envoi interrompu ou fichier trop lourd pour le serveur.']);
        if (isset($v['tags'])) {
            $v['tags'] = array_values(array_filter(array_map('trim', is_array($t = json_decode($v['tags'], true)) ? $t : explode(',', $v['tags']))));
        }
        try {
            $f = $this->svc->store(app('tenant'), $r->user(), $r->file('file')->get(), $r->file('file')->getClientOriginalName(), $v['folder_id'] ?? null, $v);
        } catch (\DomainException $e) {
            return $this->fail($e);
        }

        return response()->json(['data' => $f->toSyncArray()], 201);
    }

    // ---------------------------------------------------------------- envoi par morceaux (gros fichiers)

    /** Dossier temporaire des envois en cours (purgé après 24 h). */
    protected function chunkDir(): string
    {
        $dir = storage_path('app/uploads-tmp/'.app('tenant')->id);
        @mkdir($dir, 0775, true);
        foreach (glob($dir.'/*') ?: [] as $old) {
            if (@filemtime($old) < time() - 86400) {
                @unlink($old);
            }
        }

        return $dir;
    }

    /** Début d'un envoi par morceaux : contrôles (taille, espace, dossier) avant le premier octet. */
    public function uploadInit(Request $r)
    {
        $v = $r->validate([
            'name' => 'required|string|max:200', 'size' => 'required|integer|min:1', 'folder_id' => 'nullable|uuid', 'description' => 'nullable|string|max:5000',
            'tags' => 'nullable|string', 'partner_id' => ['nullable', 'uuid', \App\Support\TenantRef::of('partners')], 'employee_id' => ['nullable', 'uuid', \App\Support\TenantRef::of('rh_employees')], 'expires_at' => 'nullable|date',
            'source_type' => 'nullable|string|max:30', 'source_id' => 'nullable|string|max:64',
        ]);
        $c = app('tenant');
        $s = $this->svc->settings($c);
        if ($v['size'] > $s['max_upload_mb'] * 1048576) {
            return $this->fail(new \DomainException('Fichier trop lourd ('.DocumentService::human($s['max_upload_mb'] * 1048576).' maximum).'));
        }
        $u = $this->svc->usage($c);
        if ($u['used'] + $v['size'] > $u['quota']) {
            return $this->fail(new \DomainException('Espace de stockage de la société plein ('.DocumentService::human($u['quota']).').'));
        }
        if (! DocumentAccess::canSee($r->user(), $v['folder_id'] ?? null)) {
            return $this->fail(new \DomainException('Vous n\'avez pas accès à ce dossier.'));
        }
        $id = (string) \Illuminate\Support\Str::uuid();
        $dir = $this->chunkDir();
        file_put_contents($dir.'/'.$id.'.json', json_encode($v + ['user_id' => $r->user()->id]));
        touch($dir.'/'.$id.'.part');

        return response()->json(['id' => $id, 'chunk' => 4 * 1048576, 'received' => 0], 201);
    }

    protected function chunkMeta(Request $r, string $id): array
    {
        $dir = $this->chunkDir();
        $meta = is_file($dir.'/'.$id.'.json') ? json_decode((string) file_get_contents($dir.'/'.$id.'.json'), true) : null;
        abort_unless(is_array($meta) && (int) $meta['user_id'] === $r->user()->id, 404, 'Envoi introuvable ou expiré : recommencez.');

        return [$meta, $dir.'/'.$id.'.part'];
    }

    /** Un morceau, à la position indiquée ; renvoyé si déjà reçu (reprise après coupure). */
    public function uploadChunk(Request $r, string $id)
    {
        [$meta, $part] = $this->chunkMeta($r, $id);
        $v = $r->validate(['offset' => 'required|integer|min:0', 'chunk' => 'required|file|max:8192'], ['chunk.uploaded' => 'Morceau interrompu : nouvel essai.']);
        clearstatcache(true, $part);
        $have = (int) filesize($part);
        if ($v['offset'] > $have) {
            return response()->json(['message' => 'Morceau manquant.', 'received' => $have], 409);
        }
        $data = $r->file('chunk')->get();
        if ($v['offset'] + strlen($data) > (int) $meta['size']) {
            return response()->json(['message' => 'Taille annoncée dépassée.', 'received' => $have], 422);
        }
        $h = fopen($part, 'c+b');
        flock($h, LOCK_EX);
        ftruncate($h, $v['offset']);
        fseek($h, $v['offset']);
        fwrite($h, $data);
        fflush($h);
        flock($h, LOCK_UN);
        fclose($h);
        clearstatcache(true, $part);

        return ['received' => (int) filesize($part)];
    }

    /** Dernier morceau reçu : le document est créé (le gros fichier n'est jamais chargé en mémoire). */
    public function uploadComplete(Request $r, string $id)
    {
        [$meta, $part] = $this->chunkMeta($r, $id);
        clearstatcache(true, $part);
        if ((int) filesize($part) !== (int) $meta['size']) {
            return response()->json(['message' => 'Fichier incomplet : reprenez l\'envoi.', 'received' => (int) filesize($part)], 409);
        }
        if (isset($meta['tags'])) {
            $meta['tags'] = array_values(array_filter(array_map('trim', is_array($t = json_decode($meta['tags'], true)) ? $t : explode(',', $meta['tags']))));
        }
        try {
            $f = $this->svc->storePath(app('tenant'), $r->user(), $part, $meta['name'], $meta['folder_id'] ?? null, array_diff_key($meta, ['user_id' => 1, 'size' => 1, 'name' => 1]));
        } catch (\DomainException $e) {
            return $this->fail($e);
        } finally {
            @unlink(dirname($part).'/'.$id.'.json');
            @unlink($part);
        }

        return response()->json(['data' => $f->toSyncArray()], 201);
    }

    public function newVersion(Request $r, string $id)
    {
        $f = $this->file($r, $id);
        $v = $r->validate(['file' => 'required|file', 'comment' => 'nullable|string|max:255']);
        try {
            $f = $this->svc->store(app('tenant'), $r->user(), $r->file('file')->get(), $r->file('file')->getClientOriginalName(), $f->folder_id, [], $f, $v['comment'] ?? null);
        } catch (\DomainException $e) {
            return $this->fail($e);
        }

        return ['data' => $f->toSyncArray()];
    }

    public function download(Request $r, string $id)
    {
        $f = $this->file($r, $id, $r->boolean('trash'));
        $v = $r->filled('v') ? DocVersion::where('file_id', $f->id)->where('number', (int) $r->query('v'))->firstOrFail() : DocVersion::where('file_id', $f->id)->where('number', $f->current_version)->first();
        $name = $v && $v->number !== $f->current_version ? pathinfo($f->name, PATHINFO_FILENAME).' (v'.$v->number.')'.($f->extension ? '.'.$f->extension : '') : $f->name;

        return $this->svc->serve($v, $f->path, \App\Support\SafeDownload::headers($v?->mime ?? $f->mime, (string) $name, $r->boolean('inline')));
    }

    public const IMAGE_EXT = ['jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp'];

    public const MEDIA_EXT = ['mp4' => 'video/mp4', 'webm' => 'video/webm', 'mov' => 'video/mp4', 'm4v' => 'video/mp4', 'ogv' => 'video/ogg',
        'mp3' => 'audio/mpeg', 'm4a' => 'audio/mp4', 'aac' => 'audio/aac', 'wav' => 'audio/wav', 'ogg' => 'audio/ogg', 'opus' => 'audio/ogg'];

    /** Vignette JPEG (480 px) d'une image ou d'une vidéo, pour la grille des documents ; gardée en cache par version. */
    public function thumb(Request $r, string $id)
    {
        $f = $this->file($r, $id);
        $ext = strtolower((string) $f->extension);
        $video = isset(self::MEDIA_EXT[$ext]) && str_starts_with(self::MEDIA_EXT[$ext], 'video/');
        abort_unless(in_array($ext, self::IMAGE_EXT, true) || $video, 404);
        $disk = Storage::disk('local');
        $cache = 'cache/doc-thumbs/'.$f->id.'-'.$f->current_version.'.jpg';
        $miss = 'cache/doc-thumbs/'.$f->id.'-'.$f->current_version.'.none';
        abort_if($disk->exists($miss), 404);
        if (! $disk->exists($cache)) {
            $v = DocVersion::where('file_id', $f->id)->where('number', $f->current_version)->first();
            $pool = app(\App\Storage\StoragePool::class);
            $path = $v?->path ?? $f->path;
            abort_unless($path && $pool->exists($v?->backend_id, $path), 404);
            [$local, $temp] = $pool->localPath($v?->backend_id, $path);
            try {
                $jpg = $video ? \App\Support\Thumbnailer::videoFrame($local) : \App\Support\Thumbnailer::image($local);
                if ($jpg === null) {
                    $disk->put($miss, '1'); // pas de GD ni de ffmpeg sur ce serveur : l'appli garde l'icône

                    abort(404);
                }
                $disk->put($cache, $jpg);
            } finally {
                if ($temp && is_file($local)) {
                    @unlink($local);
                }
            }
        }

        return response()->file($disk->path($cache), ['Content-Type' => 'image/jpeg', 'Cache-Control' => 'private, max-age=604800']);
    }

    /** Lecture d'une vidéo ou d'un son dans l'application : lien signé (2 h) vers un lecteur et vers le flux. */
    public function media(Request $r, string $id)
    {
        $f = $this->file($r, $id);
        abort_unless(isset(self::MEDIA_EXT[strtolower((string) $f->extension)]), 422, 'Ce fichier ne se lit pas dans le lecteur.');
        $exp = now()->addHours(2);

        // Liens relatifs : l'application les complète avec l'adresse du serveur qu'elle utilise (domaine propre, sous-domaine…)
        return ['data' => [
            'player' => \Illuminate\Support\Facades\URL::temporarySignedRoute('documents.player', $exp, ['id' => $f->id], false),
            'stream' => \Illuminate\Support\Facades\URL::temporarySignedRoute('documents.stream', $exp, ['id' => $f->id], false),
        ]];
    }

    /** Flux du fichier (lien signé) : lecture progressive, le serveur accepte les plages d'octets. */
    public function stream(Request $r, string $id)
    {
        $f = DocFile::withoutGlobalScopes()->findOrFail($id);
        $mime = self::MEDIA_EXT[strtolower((string) $f->extension)] ?? null;
        abort_unless($mime, 404);
        $v = DocVersion::withoutGlobalScopes()->where('file_id', $f->id)->where('number', $f->current_version)->first();
        $ext = strtolower((string) $f->extension);

        return $this->svc->serve($v, $f->path, ['Content-Type' => $mime, 'Cache-Control' => 'private, max-age=7200', 'X-Content-Type-Options' => 'nosniff', 'Content-Disposition' => 'inline; filename="media.'.$ext.'"'], $r);
    }

    /** Page du lecteur (lien signé) affichée dans l'application. */
    public function player(Request $r, string $id)
    {
        $f = DocFile::withoutGlobalScopes()->findOrFail($id);
        $mime = self::MEDIA_EXT[strtolower((string) $f->extension)] ?? null;
        abort_unless($mime, 404);
        $src = \Illuminate\Support\Facades\URL::temporarySignedRoute('documents.stream', now()->addHours(2), ['id' => $f->id], false);
        $tag = str_starts_with($mime, 'audio/') ? 'audio' : 'video';
        $name = e($f->name);
        $html = '<!doctype html><html lang="fr"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>'.$name.'</title>'
            .'<style>html,body{margin:0;height:100%;background:#0b1220;color:#e2e8f0;font-family:system-ui,sans-serif}.w{height:100%;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:14px}'
            .'video{max-width:100%;max-height:calc(100% - 40px);background:#000;outline:0}audio{width:min(560px,90%)}.n{font-size:14px;opacity:.75;padding:0 16px;text-align:center}</style></head>'
            .'<body><div class="w"><'.$tag.' src="'.e($src).'" controls autoplay playsinline preload="metadata" controlslist="nodownload"></'.$tag.'><div class="n">'.$name.'</div></div></body></html>';

        return response($html, 200, ['Content-Type' => 'text/html; charset=utf-8', 'Cache-Control' => 'private, no-store', 'X-Robots-Tag' => 'noindex',
            'X-Frame-Options' => 'SAMEORIGIN', 'Content-Security-Policy' => "default-src 'none'; media-src 'self'; style-src 'unsafe-inline'; frame-ancestors 'self'"]);
    }

    public function versions(Request $r, string $id)
    {
        $f = $this->file($r, $id);
        $users = User::where('company_id', $f->company_id)->pluck('name', 'id');

        return ['data' => DocVersion::where('file_id', $f->id)->orderByDesc('number')->get()->map(fn ($v) => $v->toArray() + ['user_name' => $users[$v->user_id] ?? null, 'current' => $v->number === $f->current_version])];
    }

    public function restoreVersion(Request $r, string $id, int $number)
    {
        $f = $this->file($r, $id);
        try {
            $f = $this->svc->restoreVersion(app('tenant'), $r->user(), $f, $number);
        } catch (\DomainException $e) {
            return $this->fail($e);
        }

        return ['data' => $f->toSyncArray()];
    }

    public function trash(Request $r)
    {
        $q = DocFile::onlyTrashed()->orderByDesc('deleted_at');
        if (! DocumentAccess::isAdmin($r->user())) {
            $q->where('deleted_by', $r->user()->id);
        }
        $users = User::where('company_id', app('tenant')->id)->pluck('name', 'id');

        return ['data' => $q->limit(500)->get()->map(fn ($f) => $f->toArray() + ['deleted_by_name' => $users[$f->deleted_by] ?? null, 'path_label' => DocumentAccess::path($f->folder_id), 'purge_at' => $f->deleted_at->copy()->addDays(30)->toDateString()])];
    }

    public function restore(Request $r, string $id)
    {
        $f = $this->file($r, $id, true);
        $this->svc->restore($f);

        return ['data' => $f->fresh()->toSyncArray()];
    }

    public function purge(Request $r, string $id)
    {
        abort_unless(DocumentAccess::isAdmin($r->user()), 403, 'Réservé aux administrateurs des documents.');
        $this->svc->purge(DocFile::onlyTrashed()->findOrFail($id));

        return ['ok' => true];
    }

    public function emptyTrash(Request $r)
    {
        abort_unless(DocumentAccess::isAdmin($r->user()), 403, 'Réservé aux administrateurs des documents.');
        $n = 0;
        foreach (DocFile::onlyTrashed()->get() as $f) {
            $this->svc->purge($f);
            $n++;
        }

        return ['purged' => $n];
    }

    public function search(Request $r)
    {
        $v = $r->validate(['q' => 'required|string|max:120', 'folder_id' => 'nullable|uuid']);

        return ['data' => $this->svc->search($r->user(), $v['q'], $v['folder_id'] ?? null)];
    }

    public function shares(Request $r)
    {
        $q = DocShare::query()->whereNull('revoked_at')->orderByDesc('created_at');
        if ($r->filled('file_id')) {
            $this->file($r, $r->query('file_id'));
            $q->where('file_id', $r->query('file_id'));
        } elseif ($r->filled('folder_id')) {
            abort_unless(DocumentAccess::canSee($r->user(), $r->query('folder_id')), 404);
            $q->where('folder_id', $r->query('folder_id'));
        }

        return ['data' => $q->get()->filter(fn ($s) => DocumentAccess::canSee($r->user(), $s->folder_id ?? DocFile::find($s->file_id)?->folder_id))
            ->map(fn ($s) => $s->toArray() + ['url' => $s->url(), 'direct_url' => $s->directUrl(), 'active' => $s->active()])->values()];
    }

    public function share(Request $r)
    {
        $v = $r->validate(['file_id' => 'required_without:folder_id|nullable|uuid', 'folder_id' => 'required_without:file_id|nullable|uuid',
            'expires_days' => 'nullable|integer|min:1|max:365', 'password' => 'nullable|string|min:4|max:60', 'max_downloads' => 'nullable|integer|min:1|max:10000']);
        $file = ! empty($v['file_id']) ? $this->file($r, $v['file_id']) : null;
        $folder = null;
        if (! $file) {
            $folder = Folder::findOrFail($v['folder_id']);
            abort_unless(DocumentAccess::canSee($r->user(), $folder->id), 404);
        }
        $s = $this->svc->share($r->user(), $file, $folder, $v);

        return response()->json(['data' => $s->toArray() + ['url' => $s->url(), 'direct_url' => $s->directUrl(), 'active' => true]], 201);
    }

    public function revoke(Request $r, int $id)
    {
        $s = DocShare::findOrFail($id);
        abort_unless(DocumentAccess::canSee($r->user(), $s->folder_id ?? DocFile::withTrashed()->find($s->file_id)?->folder_id), 404);
        $s->forceFill(['revoked_at' => now()])->save();

        return ['ok' => true];
    }

    /** Personnes avec qui le document est partagé, et collègues à qui on peut le partager. */
    public function members(Request $r, string $id)
    {
        $f = $this->file($r, $id);
        $users = User::where('company_id', $f->company_id)->where('is_active', true)->orderBy('name')->get();
        $rows = \Illuminate\Support\Facades\DB::table('dc_file_members')->where('file_id', $f->id)->get()->keyBy('user_id');
        $card = fn ($u) => ['id' => $u->id, 'name' => $u->name, 'email' => $u->email, 'avatar_url' => $u->avatar_url ?? null];

        return ['data' => [
            'owner' => ($o = $users->firstWhere('id', $f->owner_id)) ? $card($o) : null,
            'members' => $rows->map(fn ($m) => ($u = $users->firstWhere('id', $m->user_id)) ? $card($u) + ['role' => $m->role] : null)->filter()->values(),
            // Collègues qui voient déjà le document par son dossier
            'folder_access' => DocumentAccess::effective($f->folder_id)['access'],
            // Collègues à qui partager : seulement pour qui peut partager, et seulement ceux qui ont accès aux Documents
            'colleagues' => ($canShare = $this->canShare($r->user(), $f))
                ? $users->reject(fn ($u) => $u->id === $f->owner_id || $rows->has($u->id))->filter(fn ($u) => $u->hasPermission('documents.view|documents.manage|documents.admin'))->map($card)->values()
                : [],
            'can_manage' => $canShare,
        ]];
    }

    protected function canShare($user, DocFile $f): bool
    {
        return DocumentAccess::canSee($user, $f->folder_id) && ($user->hasPermission('documents.manage') || DocumentAccess::isAdmin($user)) || (int) $f->owner_id === (int) $user->id;
    }

    public function addMembers(Request $r, string $id)
    {
        $f = $this->file($r, $id);
        abort_unless($this->canShare($r->user(), $f), 403, 'Seuls les gestionnaires du dossier peuvent partager ce document.');
        $v = $r->validate(['user_ids' => 'required|array|min:1|max:50', 'user_ids.*' => 'integer', 'role' => 'required|in:viewer,editor', 'message' => 'nullable|string|max:500']);
        $ids = User::where('company_id', $f->company_id)->where('is_active', true)->whereIn('id', $v['user_ids'])->where('id', '!=', $f->owner_id)->get()
            ->filter(fn ($u) => $u->hasPermission('documents.view|documents.manage|documents.admin'))->pluck('id')->values();
        abort_if($ids->isEmpty(), 422, 'Ces personnes n\'ont pas accès au module Documents : donnez-leur d\'abord ce droit.');
        foreach ($ids as $uid) {
            \Illuminate\Support\Facades\DB::table('dc_file_members')->updateOrInsert(['file_id' => $f->id, 'user_id' => $uid],
                ['company_id' => $f->company_id, 'role' => $v['role'], 'added_by' => $r->user()->id, 'updated_at' => now(), 'created_at' => now()]);
        }
        DocumentAccess::flush();
        $f->touch();
        \App\Models\AppNotification::send($f->company_id, $ids->all(), 'documents', $r->user()->name.' a partagé « '.$f->name.' » avec vous',
            trim(($v['role'] === 'editor' ? 'Vous pouvez le modifier.' : 'Vous pouvez le consulter.').' '.($v['message'] ?? '')), 'documents', $f->id);

        return $this->members($r, $id);
    }

    public function updateMember(Request $r, string $id, int $userId)
    {
        $f = $this->file($r, $id);
        abort_unless($this->canShare($r->user(), $f), 403, 'Seuls les gestionnaires du dossier peuvent modifier le partage.');
        $v = $r->validate(['role' => 'required|in:viewer,editor,remove']);
        $q = \Illuminate\Support\Facades\DB::table('dc_file_members')->where('file_id', $f->id)->where('user_id', $userId);
        $v['role'] === 'remove' ? $q->delete() : $q->update(['role' => $v['role'], 'updated_at' => now()]);
        DocumentAccess::flush();
        $f->touch();

        return $this->members($r, $id);
    }

    public function roles()
    {
        return ['data' => Role::where('company_id', app('tenant')->id)->orderBy('name')->get(['id', 'name'])];
    }
}
