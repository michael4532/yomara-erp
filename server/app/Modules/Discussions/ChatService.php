<?php

namespace App\Modules\Discussions;

use App\Models\User;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Storage;
use Illuminate\Support\Facades\URL;
use Illuminate\Support\Str;

/** Discussions d'équipe : conversations privées et groupes entre les membres d'une même entreprise. */
class ChatService
{
    public const COLORS = ['#1F6FEB', '#12A150', '#8E44AD', '#FF7A00', '#D93025', '#0FA3B1', '#9A6B00', '#B3261E'];

    protected function companyId(): int
    {
        return (int) app('tenant')->id;
    }

    /** Conversation dont l'utilisateur est membre (sinon 404). */
    public function conversation(string $id, User $u): object
    {
        $c = DB::table('chat_conversations')->where('id', $id)->where('company_id', $this->companyId())->first();
        abort_unless($c && $this->member($id, $u->id), 404);

        return $c;
    }

    public function member(string $convId, int $userId): ?object
    {
        return DB::table('chat_members')->where('conversation_id', $convId)->where('user_id', $userId)->whereNull('left_at')->first();
    }

    public function memberIds(string $convId): array
    {
        return DB::table('chat_members')->where('conversation_id', $convId)->whereNull('left_at')->pluck('user_id')->map(fn ($i) => (int) $i)->all();
    }

    /** Annuaire : les collègues actifs de l'entreprise. */
    public function people(User $me): array
    {
        $online = now()->subMinutes(5);

        return User::where('company_id', $this->companyId())->where('is_active', true)->where('id', '!=', $me->id)->orderBy('name')
            ->get()
            ->map(fn ($u) => ['id' => $u->id, 'name' => $u->name, 'email' => $u->email, 'phone' => $u->phone, 'job_title' => $u->job_title, 'avatar_url' => \App\Http\Controllers\Api\ProfileController::avatarUrl($u->avatar_path),
                'online' => $u->last_seen_at && $u->last_seen_at->gt($online), 'last_seen_at' => $u->last_seen_at?->toIso8601String()] + \App\Http\Controllers\Api\ProfileController::card($u))->all();
    }

    /** Liste des conversations de l'utilisateur, la plus récente en premier. */
    public function list(User $u, string $filter = 'all', ?string $q = null): array
    {
        $rows = DB::table('chat_conversations as c')->join('chat_members as m', 'm.conversation_id', '=', 'c.id')
            ->where('c.company_id', $this->companyId())->where('m.user_id', $u->id)->whereNull('m.left_at')
            ->select('c.*', 'm.last_read_id', 'm.last_delivered_id', 'm.muted', 'm.pinned')
            ->orderByDesc('m.pinned')->orderByRaw('coalesce(c.last_message_at, c.created_at) desc')->limit(500)->get();
        $ids = $rows->pluck('id')->all();
        $this->delivered($u, $rows);
        $members = DB::table('chat_members as m')->join('users as u', 'u.id', '=', 'm.user_id')->whereIn('m.conversation_id', $ids)->whereNull('m.left_at')
            ->get(['m.conversation_id', 'u.id', 'u.name', 'u.job_title', 'u.avatar_path', 'u.last_seen_at'])->groupBy('conversation_id');
        $last = DB::table('chat_messages as x')->leftJoin('users as u', 'u.id', '=', 'x.user_id')->whereIn('x.id', $rows->pluck('last_message_id')->filter()->all())
            ->get(['x.id', 'x.kind', 'x.body', 'x.user_id', 'x.deleted_at', 'x.file_name', 'u.name as user_name'])->keyBy('id');
        // Non lus de toutes les conversations en une requête
        $unreadAll = $rows->isEmpty() ? collect() : DB::table('chat_messages as x')->join('chat_members as mm', function ($j) use ($u) {
            $j->on('mm.conversation_id', '=', 'x.conversation_id')->where('mm.user_id', '=', $u->id);
        })->whereIn('x.conversation_id', $ids)->whereColumn('x.id', '>', 'mm.last_read_id')->whereNull('x.deleted_at')
            ->where(fn ($w) => $w->whereNull('x.user_id')->orWhere('x.user_id', '!=', $u->id))
            ->groupBy('x.conversation_id')->selectRaw('x.conversation_id, COUNT(*) n')->pluck('n', 'conversation_id');
        $out = [];
        foreach ($rows as $c) {
            $unread = (int) ($unreadAll[$c->id] ?? 0);
            $mem = collect($members[$c->id] ?? []);
            $other = $c->type === 'direct' ? $mem->firstWhere('id', '!=', $u->id) : null;
            $name = $c->type === 'direct' ? ($other->name ?? 'Conversation') : ($c->name ?: $mem->pluck('name')->take(3)->implode(', '));
            $l = $c->last_message_id ? ($last[$c->last_message_id] ?? null) : null;
            $row = [
                'id' => $c->id, 'type' => $c->type, 'name' => $name, 'description' => $c->description, 'color' => $c->color ?: self::COLORS[crc32($c->id) % count(self::COLORS)],
                'unread' => $unread, 'muted' => (bool) $c->muted, 'pinned' => (bool) $c->pinned,
                'members' => $mem->map(fn ($m) => ['id' => (int) $m->id, 'name' => $m->name, 'job_title' => $m->job_title, 'avatar_url' => \App\Http\Controllers\Api\ProfileController::avatarUrl($m->avatar_path), 'online' => $m->last_seen_at && Carbon::parse($m->last_seen_at)->gt(now()->subMinutes(5))])->values()->all(),
                'other_id' => $other ? (int) $other->id : null,
                'avatar_url' => $other ? \App\Http\Controllers\Api\ProfileController::avatarUrl($other->avatar_path) : null,
                'job_title' => $other->job_title ?? null,
                'online' => $other ? ($other->last_seen_at && Carbon::parse($other->last_seen_at)->gt(now()->subMinutes(5))) : false,
                'last' => $l ? ['kind' => $l->kind, 'text' => $this->preview($l), 'user_id' => $l->user_id, 'user_name' => $l->user_name] : null,
                'last_at' => $c->last_message_at ? Carbon::parse($c->last_message_at)->toIso8601String() : Carbon::parse($c->created_at)->toIso8601String(),
                'created_by' => $c->created_by,
            ];
            if ($filter === 'unread' && ! $unread) {
                continue;
            }
            if (in_array($filter, ['direct', 'group'], true) && $c->type !== $filter) {
                continue;
            }
            if ($q && ! str_contains(mb_strtolower($name.' '.$mem->pluck('name')->implode(' ')), mb_strtolower($q))) {
                continue;
            }
            $out[] = $row;
        }

        return $out;
    }

    protected function preview(object $m): string
    {
        if ($m->deleted_at) {
            return 'Message supprimé';
        }

        return match ($m->kind) {
            'audio' => '🎤 Message vocal',
            'image' => '📷 Photo',
            'file' => '📎 '.($m->file_name ?: 'Fichier'),
            'meet' => '📹 Réunion : '.Str::limit((string) $m->body, 60),
            default => Str::limit((string) $m->body, 90),
        };
    }

    /** Conversation privée avec un collègue (créée au premier message). */
    public function direct(User $me, int $otherId): string
    {
        abort_if($otherId === $me->id, 422, 'Choisissez un collègue.');
        abort_unless(User::where('company_id', $this->companyId())->where('id', $otherId)->where('is_active', true)->exists(), 404);
        $key = min($me->id, $otherId).'-'.max($me->id, $otherId);
        $c = DB::table('chat_conversations')->where('company_id', $this->companyId())->where('type', 'direct')->where('direct_key', $key)->first();
        if ($c) {
            DB::table('chat_members')->where('conversation_id', $c->id)->whereIn('user_id', [$me->id, $otherId])->update(['left_at' => null]);

            return $c->id;
        }
        $id = (string) Str::uuid();
        DB::table('chat_conversations')->insert(['id' => $id, 'company_id' => $this->companyId(), 'type' => 'direct', 'direct_key' => $key, 'created_by' => $me->id, 'created_at' => now(), 'updated_at' => now()]);
        foreach ([$me->id, $otherId] as $uid) {
            DB::table('chat_members')->insert(['conversation_id' => $id, 'user_id' => $uid, 'role' => 'member', 'created_at' => now(), 'updated_at' => now()]);
        }

        return $id;
    }

    public function group(User $me, string $name, array $userIds, ?string $description = null): string
    {
        $ids = User::where('company_id', $this->companyId())->where('is_active', true)->whereIn('id', $userIds)->pluck('id')->map(fn ($i) => (int) $i)->all();
        $id = (string) Str::uuid();
        DB::table('chat_conversations')->insert(['id' => $id, 'company_id' => $this->companyId(), 'type' => 'group', 'name' => mb_substr($name, 0, 120), 'description' => $description,
            'color' => self::COLORS[array_rand(self::COLORS)], 'created_by' => $me->id, 'created_at' => now(), 'updated_at' => now()]);
        foreach (array_unique(array_merge([$me->id], $ids)) as $uid) {
            DB::table('chat_members')->insert(['conversation_id' => $id, 'user_id' => $uid, 'role' => $uid === $me->id ? 'admin' : 'member', 'created_at' => now(), 'updated_at' => now()]);
        }
        $this->system($id, $me->name.' a créé le groupe « '.$name.' »');

        return $id;
    }

    public function addMembers(object $c, User $me, array $userIds): void
    {
        abort_unless($c->type === 'group', 422, 'Une conversation privée reste à deux : créez un groupe.');
        $users = User::where('company_id', $this->companyId())->where('is_active', true)->whereIn('id', $userIds)->get(['id', 'name']);
        foreach ($users as $u) {
            DB::table('chat_members')->updateOrInsert(['conversation_id' => $c->id, 'user_id' => $u->id], ['left_at' => null, 'role' => 'member', 'updated_at' => now(), 'created_at' => now()]);
        }
        if ($users->isNotEmpty()) {
            $this->system($c->id, $me->name.' a ajouté '.$users->pluck('name')->implode(', '));
        }
    }

    public function leave(object $c, User $me, ?int $userId = null): void
    {
        $uid = $userId ?? $me->id;
        if ($uid !== $me->id) {
            abort_unless($c->type === 'group' && ($this->member($c->id, $me->id)->role ?? '') === 'admin', 403, 'Seul un administrateur du groupe retire un membre.');
        }
        DB::table('chat_members')->where('conversation_id', $c->id)->where('user_id', $uid)->update(['left_at' => now()]);
        if ($c->type === 'group') {
            $name = User::find($uid)?->name;
            $this->system($c->id, $uid === $me->id ? $name.' a quitté le groupe' : $me->name.' a retiré '.$name);
            if (! DB::table('chat_members')->where('conversation_id', $c->id)->whereNull('left_at')->where('role', 'admin')->exists()) {
                $next = DB::table('chat_members')->where('conversation_id', $c->id)->whereNull('left_at')->orderBy('id')->first();
                if ($next) {
                    DB::table('chat_members')->where('id', $next->id)->update(['role' => 'admin']);
                }
            }
        }
    }

    public function system(string $convId, string $text): void
    {
        $id = DB::table('chat_messages')->insertGetId(['company_id' => $this->companyId(), 'conversation_id' => $convId, 'user_id' => null, 'kind' => 'system', 'body' => $text, 'created_at' => now(), 'updated_at' => now()]);
        DB::table('chat_conversations')->where('id', $convId)->update(['last_message_id' => $id, 'last_message_at' => now()]);
        $this->bump($this->memberIds($convId));
    }

    /** Messages d'une conversation : les plus récents, ou avant / après un message, ou un jour, ou une recherche. */
    public function messages(object $c, array $o): array
    {
        $q = DB::table('chat_messages as x')->leftJoin('users as u', 'u.id', '=', 'x.user_id')->where('x.conversation_id', $c->id)
            ->select('x.*', 'u.name as user_name', 'u.avatar_path as user_avatar');
        if (! empty($o['after'])) {
            $q->where('x.id', '>', (int) $o['after'])->orderBy('x.id')->limit(200);
            $rows = $q->get();
        } else {
            if (! empty($o['before'])) {
                $q->where('x.id', '<', (int) $o['before']);
            }
            if (! empty($o['day'])) {
                $q->whereDate('x.created_at', $o['day']);
            }
            if (! empty($o['q'])) {
                $q->whereNull('x.deleted_at')->where(fn ($w) => $w->where('x.body', 'like', '%'.$o['q'].'%')->orWhere('x.file_name', 'like', '%'.$o['q'].'%'));
            }
            if (! empty($o['kind'])) {
                $o['kind'] === 'files' ? $q->whereIn('x.kind', ['image', 'file', 'audio']) : $q->where('x.kind', $o['kind']);
            }
            if (! empty($o['user_id'])) {
                $q->where('x.user_id', (int) $o['user_id']);
            }
            $rows = $q->orderByDesc('x.id')->limit((int) ($o['limit'] ?? 60))->get()->reverse()->values();
        }
        $replies = DB::table('chat_messages as x')->leftJoin('users as u', 'u.id', '=', 'x.user_id')->whereIn('x.id', $rows->pluck('reply_to_id')->filter()->all())
            ->get(['x.id', 'x.kind', 'x.body', 'x.file_name', 'x.deleted_at', 'u.name as user_name'])->keyBy('id');

        return $rows->map(fn ($m) => $this->present($m, $replies))->all();
    }

    public function present(object $m, $replies = null): array
    {
        $deleted = (bool) $m->deleted_at;
        $r = $m->reply_to_id && $replies ? ($replies[$m->reply_to_id] ?? null) : null;

        return [
            'id' => (int) $m->id, 'conversation_id' => $m->conversation_id, 'user_id' => $m->user_id ? (int) $m->user_id : null, 'user_name' => $m->user_name ?? null, 'user_avatar' => \App\Http\Controllers\Api\ProfileController::avatarUrl($m->user_avatar ?? null),
            'kind' => $m->kind, 'body' => $deleted ? null : $m->body, 'deleted' => $deleted, 'edited' => (bool) $m->edited_at,
            'file_url' => ! $deleted && $m->file_path ? URL::temporarySignedRoute('discussions.file', now()->addHours(12), ['id' => $m->id]) : null,
            'file_name' => $deleted ? null : $m->file_name, 'file_size' => $m->file_size, 'mime' => $m->mime, 'duration' => $m->duration,
            'meta' => $deleted ? null : (is_string($m->meta) ? json_decode($m->meta, true) : $m->meta),
            'reply_to' => $r ? ['id' => (int) $r->id, 'user_name' => $r->user_name, 'text' => $this->preview($r)] : null,
            'created_at' => Carbon::parse($m->created_at)->toIso8601String(),
        ];
    }

    /** Nouveau message (texte, vocal, photo, fichier ou réunion) : les autres membres sont prévenus sur leur téléphone. */
    public function send(object $c, User $me, array $d, ?\Illuminate\Http\UploadedFile $file = null, ?array $big = null): array
    {
        $kind = $d['kind'] ?? 'text';
        $row = ['company_id' => $this->companyId(), 'conversation_id' => $c->id, 'user_id' => $me->id, 'kind' => $kind, 'body' => isset($d['body']) ? trim((string) $d['body']) : null,
            'reply_to_id' => ! empty($d['reply_to']) && DB::table('chat_messages')->where('id', $d['reply_to'])->where('conversation_id', $c->id)->exists() ? (int) $d['reply_to'] : null,
            'meta' => isset($d['meta']) ? json_encode($d['meta']) : null, 'created_at' => now(), 'updated_at' => now()];
        if ($file) {
            $mime = (string) $file->getMimeType();
            $ext = strtolower($file->getClientOriginalExtension() ?: ($kind === 'audio' ? 'webm' : 'bin'));
            abort_if(in_array($ext, ['php', 'phtml', 'phar', 'exe', 'sh', 'bat', 'cmd', 'js', 'html', 'htm', 'svg'], true), 422, 'Type de fichier non accepté.');
            // Contenu réellement détecté (pas seulement l'extension) : pas de page web ni d'image vectorielle déguisées
            abort_if((bool) preg_match('#^(text/html|image/svg|application/xhtml|text/xml|application/xml|text/javascript|application/javascript|application/x-httpd-php|text/x-php|application/x-php)#i', $mime), 422, 'Type de fichier non accepté.');
            $path = 'chat/'.$this->companyId().'/'.$c->id.'/'.Str::random(24).'.'.$ext;
            // Photos, documents Office et PDF compressés : ils s'ouvrent plus vite chez les autres membres
            [$data] = \App\Support\FileOptimizer::optimize((string) file_get_contents($file->getRealPath()), $ext);
            Storage::disk('local')->put($path, $data);
            $row += ['file_path' => $path, 'file_name' => mb_substr($file->getClientOriginalName() ?: ('vocal.'.$ext), 0, 250), 'file_size' => strlen($data), 'mime' => mb_substr($mime, 0, 100)];
            if ($kind !== 'audio') {
                $row['kind'] = preg_match('#^image/(jpeg|png|gif|webp|bmp|heic|heif)$#', $mime) ? 'image' : 'file';
            }
            if ($kind === 'audio') {
                $row['duration'] = min(3600, max(0, (int) ($d['duration'] ?? 0)));
            }
        } elseif ($big) {
            // Gros fichier reçu par morceaux : déplacé tel quel (jamais chargé en mémoire)
            $mime = (new \finfo(FILEINFO_MIME_TYPE))->file($big['path']) ?: 'application/octet-stream';
            $ext = strtolower(pathinfo($big['name'], PATHINFO_EXTENSION) ?: 'bin');
            abort_if(in_array($ext, ['php', 'phtml', 'phar', 'exe', 'sh', 'bat', 'cmd', 'js', 'html', 'htm', 'svg'], true), 422, 'Type de fichier non accepté.');
            abort_if((bool) preg_match('#^(text/html|image/svg|application/xhtml|text/xml|application/xml|text/javascript|application/javascript|application/x-httpd-php|text/x-php|application/x-php)#i', $mime), 422, 'Type de fichier non accepté.');
            $path = 'chat/'.$this->companyId().'/'.$c->id.'/'.Str::random(24).'.'.$ext;
            $dest = Storage::disk('local')->path($path);
            @mkdir(dirname($dest), 0775, true);
            $size = (int) filesize($big['path']);
            abort_unless(@rename($big['path'], $dest) || (@copy($big['path'], $dest) && @unlink($big['path']) !== null), 500, 'Copie du fichier impossible.');
            $row += ['file_path' => $path, 'file_name' => mb_substr($big['name'], 0, 250), 'file_size' => $size, 'mime' => mb_substr($mime, 0, 100)];
            $row['kind'] = $kind === 'audio' ? 'audio' : (preg_match('#^image/(jpeg|png|gif|webp|bmp|heic|heif)$#', $mime) ? 'image' : 'file');
            if ($kind === 'audio') {
                $row['duration'] = min(3600, max(0, (int) ($d['duration'] ?? 0)));
            }
        } else {
            abort_if(in_array($kind, ['audio', 'image', 'file'], true), 422, 'Fichier manquant.');
            abort_if($kind === 'text' && ($row['body'] ?? '') === '', 422, 'Message vide.');
        }
        $id = DB::table('chat_messages')->insertGetId($row);
        DB::table('chat_conversations')->where('id', $c->id)->update(['last_message_id' => $id, 'last_message_at' => now(), 'updated_at' => now()]);
        DB::table('chat_members')->where('conversation_id', $c->id)->where('user_id', $me->id)->update(['last_read_id' => $id]);
        $m = DB::table('chat_messages as x')->leftJoin('users as u', 'u.id', '=', 'x.user_id')->where('x.id', $id)->select('x.*', 'u.name as user_name', 'u.avatar_path as user_avatar')->first();
        $out = $this->present($m, collect($row['reply_to_id'] ? DB::table('chat_messages as x')->leftJoin('users as u', 'u.id', '=', 'x.user_id')->where('x.id', $row['reply_to_id'])->get(['x.id', 'x.kind', 'x.body', 'x.file_name', 'x.deleted_at', 'u.name as user_name'])->keyBy('id') : []));
        Cache::forget('chat:typing:'.$c->id.':'.$me->id);
        $this->bump($this->memberIds($c->id));
        // Téléphones des autres membres (sauf conversation en sourdine)
        $to = DB::table('chat_members')->where('conversation_id', $c->id)->whereNull('left_at')->where('muted', false)->where('user_id', '!=', $me->id)->pluck('user_id')->all();
        if ($to) {
            $title = $c->type === 'group' ? ($c->name ?: 'Groupe').' · '.$me->name : $me->name;
            rescue(fn () => \App\Support\Push::queue($to, $title, $this->preview($m), ['type' => 'chat', 'module' => 'discussions', 'ref' => $c->id]), null, false);
        }

        return $out;
    }

    /**
     * Transfert d'un message (texte, photo, fichier, vocal) vers d'autres conversations dont on est membre.
     * Le fichier est recopié : il reste disponible même si l'original est supprimé. Renvoie le nombre de conversations servies.
     */
    public function forward(int $mid, User $me, array $convIds, ?string $comment = null): int
    {
        $m = DB::table('chat_messages')->where('id', $mid)->where('company_id', $this->companyId())->whereNull('deleted_at')->first();
        abort_unless($m && $this->member($m->conversation_id, $me->id), 404);
        abort_if(in_array($m->kind, ['system', 'meet'], true), 422, 'Ce message ne peut pas être transféré.');
        $n = 0;
        foreach (array_unique($convIds) as $cid) {
            $c = DB::table('chat_conversations')->where('id', $cid)->where('company_id', $this->companyId())->first();
            if (! $c || ! $this->member($cid, $me->id)) {
                continue;
            }
            if ($comment !== null && trim($comment) !== '') {
                $this->send($c, $me, ['kind' => 'text', 'body' => $comment]);
            }
            $meta = ['forwarded' => true];
            if ($m->file_path && Storage::disk('local')->exists($m->file_path)) {
                $tmp = tempnam(sys_get_temp_dir(), 'fwd');
                copy(Storage::disk('local')->path($m->file_path), $tmp);
                $this->send($c, $me, ['kind' => $m->kind, 'body' => $m->body, 'duration' => $m->duration, 'meta' => $meta], null, ['path' => $tmp, 'name' => $m->file_name ?: 'fichier']);
            } elseif ((string) $m->body !== '') {
                $this->send($c, $me, ['kind' => 'text', 'body' => $m->body, 'meta' => $meta]);
            } else {
                continue;
            }
            $n++;
        }

        return $n;
    }

    /**
     * Les messages sont arrivés sur un appareil de l'utilisateur (sa liste ou son badge vient d'être chargé) :
     * « distribué » chez les expéditeurs (deux coches grises).
     */
    public function delivered(User $u, $rows): void
    {
        $late = collect($rows)->filter(fn ($c) => $c->last_message_id && (int) $c->last_message_id > (int) ($c->last_delivered_id ?? 0));
        if ($late->isEmpty()) {
            return;
        }
        $bump = [];
        foreach ($late as $c) {
            if (DB::table('chat_members')->where('conversation_id', $c->id)->where('user_id', $u->id)->where('last_delivered_id', '<', (int) $c->last_message_id)
                ->update(['last_delivered_id' => (int) $c->last_message_id])) {
                $bump = array_merge($bump, $this->memberIds($c->id));
            }
        }
        $this->bump(array_diff($bump, [$u->id]));
    }

    public function read(object $c, User $me, ?int $lastId = null): void
    {
        $max = (int) ($lastId ?? DB::table('chat_messages')->where('conversation_id', $c->id)->max('id'));
        DB::table('chat_members')->where('conversation_id', $c->id)->where('user_id', $me->id)->where('last_delivered_id', '<', $max)->update(['last_delivered_id' => $max]);
        if (DB::table('chat_members')->where('conversation_id', $c->id)->where('user_id', $me->id)->where('last_read_id', '<', $max)->update(['last_read_id' => $max])) {
            $this->bump($this->memberIds($c->id)); // « Vu » chez les autres, non lus chez moi
        }
    }

    // ------------------------------------------------------------------ fichiers partagés

    public const FILE_TYPES = ['media', 'doc', 'audio', 'link'];

    /** Type d'un fichier partagé : photos et vidéos, documents, audios. */
    public static function fileType(object $m): string
    {
        $mime = (string) $m->mime;

        return match (true) {
            $m->kind === 'image' || str_starts_with($mime, 'image/') || str_starts_with($mime, 'video/') => 'media',
            $m->kind === 'audio' || str_starts_with($mime, 'audio/') => 'audio',
            default => 'doc',
        };
    }

    /**
     * Fichiers et liens partagés : d'une conversation, ou de toutes celles de l'utilisateur (archive),
     * par type, personne, période ou nom ; les plus récents d'abord.
     */
    public function files(User $u, array $o): array
    {
        $convIds = ! empty($o['conv']) ? [$this->conversation($o['conv'], $u)->id]
            : DB::table('chat_members as m')->join('chat_conversations as c', 'c.id', '=', 'm.conversation_id')
                ->where('c.company_id', $this->companyId())->where('m.user_id', $u->id)->whereNull('m.left_at')->pluck('c.id')->all();
        $type = $o['type'] ?? 'media';
        $base = fn () => DB::table('chat_messages as x')->whereIn('x.conversation_id', $convIds ?: ['-'])->whereNull('x.deleted_at')
            ->when(! empty($o['user_id']), fn ($q) => $q->where('x.user_id', (int) $o['user_id']))
            ->when(! empty($o['from']), fn ($q) => $q->where('x.created_at', '>=', $o['from'].' 00:00:00'))
            ->when(! empty($o['to']), fn ($q) => $q->where('x.created_at', '<=', $o['to'].' 23:59:59'));
        $ofType = function ($q, string $t) {
            $media = fn ($w) => $w->where('x.kind', 'image')->orWhere(fn ($v) => $v->where('x.kind', 'file')->where(fn ($z) => $z->where('x.mime', 'like', 'image/%')->orWhere('x.mime', 'like', 'video/%')));
            $audio = fn ($w) => $w->where('x.kind', 'audio')->orWhere(fn ($v) => $v->where('x.kind', 'file')->where('x.mime', 'like', 'audio/%'));

            return match ($t) {
                'media' => $q->where($media),
                'audio' => $q->where($audio),
                'link' => $q->where('x.kind', 'text')->where(fn ($w) => $w->where('x.body', 'like', '%http://%')->orWhere('x.body', 'like', '%https://%')),
                default => $q->where('x.kind', 'file')->where(fn ($w) => $w->whereNull('x.mime')->orWhere(fn ($v) => $v->where('x.mime', 'not like', 'image/%')->where('x.mime', 'not like', 'video/%')->where('x.mime', 'not like', 'audio/%'))),
            };
        };
        $q = $ofType($base(), $type)->leftJoin('users as u', 'u.id', '=', 'x.user_id')->leftJoin('chat_conversations as c', 'c.id', '=', 'x.conversation_id')
            ->select('x.*', 'u.name as user_name', 'u.avatar_path as user_avatar', 'c.name as conv_name', 'c.type as conv_type')
            ->when(! empty($o['q']), fn ($q) => $q->where(fn ($w) => $w->where('x.file_name', 'like', '%'.$o['q'].'%')->orWhere('x.body', 'like', '%'.$o['q'].'%')))
            ->when(! empty($o['before']), fn ($q) => $q->where('x.id', '<', (int) $o['before']))
            ->orderByDesc('x.id')->limit(min(200, (int) ($o['limit'] ?? 60)));
        $rows = $q->get();
        // Nom des conversations privées : l'autre personne
        $others = DB::table('chat_members as m')->join('users as u', 'u.id', '=', 'm.user_id')->whereIn('m.conversation_id', $rows->where('conv_type', 'direct')->pluck('conversation_id')->unique()->all())
            ->where('m.user_id', '!=', $u->id)->pluck('u.name', 'm.conversation_id');
        $out = [];
        foreach ($rows as $m) {
            $item = $this->present($m) + ['type' => $type === 'link' ? 'link' : self::fileType($m),
                'conversation' => $m->conv_type === 'direct' ? ($others[$m->conversation_id] ?? 'Conversation') : ($m->conv_name ?: 'Groupe')];
            if ($type === 'link') {
                preg_match_all('#https?://[^\s<>"\']+#i', (string) $m->body, $mm);
                foreach (array_unique($mm[0]) as $url) {
                    $out[] = $item + ['url' => rtrim($url, '.,;:!?)')];
                }
            } else {
                $out[] = $item;
            }
        }
        $counts = [];
        if (! empty($o['counts'])) {
            foreach (self::FILE_TYPES as $t) {
                $counts[$t] = $ofType($base(), $t)->count();
            }
        }

        return ['data' => $out, 'counts' => $counts, 'next' => $rows->count() >= min(200, (int) ($o['limit'] ?? 60)) ? $rows->last()?->id : null];
    }

    // ------------------------------------------------------------------ temps réel

    /** Compteur de changements de l'utilisateur : la connexion en attente (live) répond dès qu'il bouge. */
    public function rev(int $userId): int
    {
        return (int) Cache::get('chat:rev:'.$userId, 0);
    }

    /** Signale un changement aux personnes concernées (nouveau message, lecture, saisie…). */
    public function bump(array $userIds): void
    {
        foreach (array_unique(array_map('intval', $userIds)) as $uid) {
            rescue(function () use ($uid) {
                if (! Cache::add('chat:rev:'.$uid, 1, now()->addDays(7))) {
                    Cache::increment('chat:rev:'.$uid);
                }
            }, null, false);
        }
    }

    public function typing(object $c, User $me): void
    {
        Cache::put('chat:typing:'.$c->id.':'.$me->id, $me->name, now()->addSeconds(6));
        $this->bump(array_diff($this->memberIds($c->id), [$me->id]));
    }

    /** Personnes en train d'écrire dans une conversation (hors moi). */
    public function typers(object $c, User $me): array
    {
        $out = [];
        foreach (array_diff($this->memberIds($c->id), [$me->id]) as $uid) {
            if ($n = Cache::get('chat:typing:'.$c->id.':'.$uid)) {
                $out[] = $n;
            }
        }

        return $out;
    }

    /** Non lus pour la bulle flottante : total et dernières conversations concernées. */
    public function unread(User $me): array
    {
        $convs = array_values(array_filter($this->list($me), fn ($c) => $c['unread'] > 0 && ! $c['muted']));

        return ['total' => array_sum(array_column($convs, 'unread')), 'conversations' => array_slice($convs, 0, 8)];
    }
}
