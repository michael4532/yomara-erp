<?php

namespace App\Modules\Documents;

use App\Http\Controllers\Controller;
use App\Models\Company;
use App\Modules\Documents\Models\DocFile;
use App\Modules\Documents\Models\DocShare;
use App\Modules\Documents\Models\Folder;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Hash;
use Illuminate\Support\Facades\Storage;

/** Lien de partage public d'un fichier ou d'un dossier (expiration, mot de passe, nombre de téléchargements). */
class ShareController extends Controller
{
    /** @return array{0: Company, 1: DocShare} */
    protected function ctx(string $token): array
    {
        $s = strlen($token) === 32 ? DocShare::withoutGlobalScopes()->where('token_hash', hash('sha256', $token))->first() : null;
        abort_unless($s, 404);
        $c = Company::find($s->company_id);
        abort_unless($c && $c->status !== 'suspended' && $c->hasModule('documents'), 404);
        app()->instance('tenant', $c);

        return [$c, $s];
    }

    protected function files(DocShare $s)
    {
        if ($s->file_id) {
            return DocFile::where('id', $s->file_id)->get();
        }
        if (! Folder::find($s->folder_id)) {
            return collect();
        }

        return DocFile::where('folder_id', $s->folder_id)->orderBy('name')->get();
    }

    protected function unlocked(Request $r, DocShare $s): bool
    {
        return ! $s->password_hash || $r->session()->get('dshare.'.$s->id) === true;
    }

    public function show(Request $r, string $token)
    {
        [$c, $s] = $this->ctx($token);
        $files = $s->active() && $this->unlocked($r, $s) ? $this->files($s) : collect();

        return response()->view('documents.share', ['company' => $c, 's' => $s, 'token' => $token, 'files' => $files, 'locked' => ! $this->unlocked($r, $s),
            'folder' => $s->folder_id ? Folder::find($s->folder_id) : null])->header('X-Robots-Tag', 'noindex');
    }

    public function unlock(Request $r, string $token)
    {
        [, $s] = $this->ctx($token);
        if ($s->password_hash && Hash::check((string) $r->input('password'), $s->password_hash)) {
            $r->session()->put('dshare.'.$s->id, true);

            return redirect('/d/'.$token);
        }

        return back()->with('error', 'Mot de passe incorrect.');
    }

    public function download(Request $r, string $token, ?string $fileId = null)
    {
        [, $s] = $this->ctx($token);
        abort_unless($s->active() && $this->unlocked($r, $s), 403, 'Lien expiré ou protégé.');
        $f = $this->files($s)->first(fn ($x) => ! $fileId || $x->id === $fileId);
        abort_unless($f && $f->path, 404);
        $v = \App\Modules\Documents\Models\DocVersion::where('file_id', $f->id)->where('number', $f->current_version)->first();
        $res = app(\App\Modules\Documents\DocumentService::class)->serve($v, $f->path, \App\Support\SafeDownload::headers($f->mime, (string) $f->name, $r->boolean('inline')) + ['X-Robots-Tag' => 'noindex']);
        $s->forceFill(['downloads' => $s->downloads + 1, 'last_access_at' => now()])->save();

        return $res;
    }

    /** Types qu'on peut intégrer directement dans une page ou un e-mail (lien public sans mot de passe) */
    public const DIRECT = ['jpg' => 'image/jpeg', 'jpeg' => 'image/jpeg', 'png' => 'image/png', 'gif' => 'image/gif', 'webp' => 'image/webp',
        'mp4' => 'video/mp4', 'webm' => 'video/webm', 'mp3' => 'audio/mpeg', 'pdf' => 'application/pdf'];

    /**
     * Lien direct d'un fichier partagé (image surtout) : le fichier lui-même, affiché dans le navigateur, utilisable dans
     * une balise <img> d'un modèle HTML ou d'un e-mail. Seulement pour un fichier partagé seul, sans mot de passe ;
     * les affichages ne comptent pas comme des téléchargements.
     */
    public function direct(Request $r, string $token, ?string $name = null)
    {
        [, $s] = $this->ctx($token);
        abort_unless($s->file_id && ! $s->password_hash && $s->active(), 404);
        $f = DocFile::find($s->file_id);
        $mime = self::DIRECT[strtolower((string) $f?->extension)] ?? null;
        abort_unless($f && $f->path && $mime, 404);
        $v = \App\Modules\Documents\Models\DocVersion::where('file_id', $f->id)->where('number', $f->current_version)->first();
        $n = str_replace(['"', "\n", "\r"], '', (string) $f->name);

        return app(\App\Modules\Documents\DocumentService::class)->serve($v, $f->path, [
            'Content-Type' => $mime,
            'Content-Disposition' => 'inline; filename="'.$n.'"; filename*=UTF-8\'\''.rawurlencode($n),
            'X-Content-Type-Options' => 'nosniff',
            'Cross-Origin-Resource-Policy' => 'cross-origin', // affichable depuis un autre site ou une messagerie
            'Access-Control-Allow-Origin' => '*',
            'Cache-Control' => 'public, max-age=86400',
            'Content-Security-Policy' => "default-src 'none'; img-src 'self' data:; media-src 'self'; style-src 'unsafe-inline'; sandbox",
            'X-Robots-Tag' => 'noindex',
        ], $r);
    }

    /** Fichier d'une version : chemin local (copie temporaire si stockage distant). */
    protected function local(DocFile $f): ?array
    {
        $v = \App\Modules\Documents\Models\DocVersion::where('file_id', $f->id)->where('number', $f->current_version)->first();
        $path = $v?->path ?? $f->path;
        $pool = app(\App\Storage\StoragePool::class);
        if (! $path || ! $pool->exists($v?->backend_id, $path)) {
            return null;
        }

        return $pool->localPath($v?->backend_id, $path);
    }

    /** Aperçu d'une image (vignette JPEG de 480 px, gardée en cache) pour la grille du lien de partage. */
    public function preview(Request $r, string $token, string $fileId)
    {
        [, $s] = $this->ctx($token);
        abort_unless($s->active() && $this->unlocked($r, $s), 403);
        $f = $this->files($s)->first(fn ($x) => $x->id === $fileId);
        abort_unless($f && $f->path && in_array(strtolower((string) $f->extension), ['jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp'], true), 404);
        $cache = 'cache/share-previews/'.$f->id.'-'.$f->current_version.'.jpg';
        $disk = Storage::disk('local');
        if (! $disk->exists($cache)) {
            [$local, $temp] = $this->local($f) ?? [null, false];
            abort_unless($local, 404);
            try {
                $img = function_exists('imagecreatefromstring') && filesize($local) < 40 * 1048576 ? @imagecreatefromstring((string) file_get_contents($local)) : false;
                if (! $img) {
                    // Pas de GD ou format non lu : l'image d'origine
                    return response()->file($local, ['Content-Type' => $f->mime ?: 'image/jpeg', 'Cache-Control' => 'private, max-age=86400', 'X-Robots-Tag' => 'noindex']);
                }
                $w = imagesx($img);
                $h = imagesy($img);
                $k = min(1, 480 / max($w, $h));
                $tw = max(1, (int) round($w * $k));
                $th = max(1, (int) round($h * $k));
                $t = imagecreatetruecolor($tw, $th);
                imagefill($t, 0, 0, imagecolorallocate($t, 255, 255, 255)); // fond blanc pour les PNG transparents
                imagecopyresampled($t, $img, 0, 0, 0, 0, $tw, $th, $w, $h);
                ob_start();
                imagejpeg($t, null, 78);
                $disk->put($cache, (string) ob_get_clean());
                imagedestroy($img);
                imagedestroy($t);
            } finally {
                if ($temp && is_file($local)) {
                    @unlink($local);
                }
            }
        }

        return response()->file($disk->path($cache), ['Content-Type' => 'image/jpeg', 'Cache-Control' => 'private, max-age=86400', 'X-Robots-Tag' => 'noindex']);
    }

    /** Plusieurs fichiers d'un dossier partagé en une archive ZIP (sélection ou tout le dossier). */
    public function zip(Request $r, string $token)
    {
        [$c, $s] = $this->ctx($token);
        abort_unless($s->active() && $this->unlocked($r, $s), 403, 'Lien expiré ou protégé.');
        abort_unless(class_exists(\ZipArchive::class), 503, 'Archive ZIP indisponible sur ce serveur : téléchargez les fichiers un par un.');
        $ids = array_filter(explode(',', (string) $r->query('f', '')));
        $files = $this->files($s)->filter(fn ($x) => $x->path && (! $ids || in_array($x->id, $ids, true)))->values();
        abort_if($files->isEmpty(), 404, 'Aucun fichier sélectionné.');
        abort_if($files->sum('size') > 2 * 1024 * 1048576, 413, 'Sélection trop lourde (plus de 2 Go) : choisissez moins de fichiers.');
        @set_time_limit(600);
        $tmp = tempnam(sys_get_temp_dir(), 'shz');
        $z = new \ZipArchive;
        $z->open($tmp, \ZipArchive::OVERWRITE);
        $temps = [];
        $used = [];
        foreach ($files as $f) {
            $loc = $this->local($f);
            if (! $loc) {
                continue;
            }
            [$local, $temp] = $loc;
            if ($temp) {
                $temps[] = $local;
            }
            // Noms en double dans l'archive : « nom (2).ext »
            $name = str_replace(['/', '\\'], '-', (string) $f->name);
            $base = $name;
            for ($i = 2; isset($used[mb_strtolower($name)]); $i++) {
                $dot = strrpos($base, '.');
                $name = $dot ? substr($base, 0, $dot)." ($i)".substr($base, $dot) : "$base ($i)";
            }
            $used[mb_strtolower($name)] = true;
            $z->addFile($local, $name);
            // Photos, vidéos, archives : déjà compressées, rangées telles quelles (plus rapide)
            if (in_array(strtolower((string) $f->extension), ['jpg', 'jpeg', 'png', 'gif', 'webp', 'mp4', 'mov', 'mp3', 'zip', 'rar', '7z', 'docx', 'xlsx', 'pptx'], true)) {
                $z->setCompressionName($name, \ZipArchive::CM_STORE);
            }
        }
        $z->close();
        foreach ($temps as $t) {
            @unlink($t);
        }
        $s->forceFill(['downloads' => $s->downloads + 1, 'last_access_at' => now()])->save();
        $folder = $s->folder_id ? Folder::find($s->folder_id) : null;
        $label = \Illuminate\Support\Str::slug($folder->name ?? 'documents') ?: 'documents';

        return response()->download($tmp, $label.'.zip', ['Content-Type' => 'application/zip', 'X-Robots-Tag' => 'noindex'])->deleteFileAfterSend();
    }
}
