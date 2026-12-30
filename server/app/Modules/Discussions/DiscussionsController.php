<?php

namespace App\Modules\Discussions;

use App\Http\Controllers\Controller;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Storage;
use Illuminate\Support\Str;

class DiscussionsController extends Controller
{
    public function __construct(private ChatService $svc) {}

    public function index(Request $r)
    {
        $v = $r->validate(['filter' => 'nullable|in:all,unread,direct,group', 'q' => 'nullable|string|max:100']);

        return ['data' => $this->svc->list($r->user(), $v['filter'] ?? 'all', $v['q'] ?? null)];
    }

    public function people(Request $r)
    {
        return ['data' => $this->svc->people($r->user())];
    }

    public function unread(Request $r)
    {
        return ['data' => $this->svc->unread($r->user())];
    }

    public function store(Request $r)
    {
        $v = $r->validate(['type' => 'required|in:direct,group', 'user_id' => 'required_if:type,direct|integer', 'name' => 'required_if:type,group|nullable|string|max:120',
            'user_ids' => 'required_if:type,group|array|max:500', 'user_ids.*' => 'integer', 'description' => 'nullable|string|max:500']);
        $id = $v['type'] === 'direct' ? $this->svc->direct($r->user(), (int) $v['user_id']) : $this->svc->group($r->user(), $v['name'], $v['user_ids'], $v['description'] ?? null);

        return response()->json(['data' => collect($this->svc->list($r->user()))->firstWhere('id', $id)], 201);
    }

    public function update(Request $r, string $id)
    {
        $c = $this->svc->conversation($id, $r->user());
        $v = $r->validate(['name' => 'sometimes|string|max:120', 'description' => 'nullable|string|max:500', 'muted' => 'boolean', 'pinned' => 'boolean']);
        $mine = array_intersect_key($v, array_flip(['muted', 'pinned']));
        if ($mine) {
            DB::table('chat_members')->where('conversation_id', $id)->where('user_id', $r->user()->id)->update($mine);
        }
        $conv = array_intersect_key($v, array_flip(['name', 'description']));
        if ($conv) {
            abort_unless($c->type === 'group', 422, 'Seul un groupe a un nom.');
            DB::table('chat_conversations')->where('id', $id)->update($conv + ['updated_at' => now()]);
            if (isset($conv['name']) && $conv['name'] !== $c->name) {
                $this->svc->system($id, $r->user()->name.' a renommé le groupe « '.$conv['name'].' »');
            }
        }

        return ['data' => collect($this->svc->list($r->user()))->firstWhere('id', $id)];
    }

    public function addMembers(Request $r, string $id)
    {
        $v = $r->validate(['user_ids' => 'required|array|min:1|max:500', 'user_ids.*' => 'integer']);
        $this->svc->addMembers($this->svc->conversation($id, $r->user()), $r->user(), $v['user_ids']);

        return ['data' => collect($this->svc->list($r->user()))->firstWhere('id', $id)];
    }

    public function removeMember(Request $r, string $id, int $uid)
    {
        $this->svc->leave($this->svc->conversation($id, $r->user()), $r->user(), $uid);

        return response()->noContent();
    }

    public function messages(Request $r, string $id)
    {
        $c = $this->svc->conversation($id, $r->user());
        $v = $r->validate(['before' => 'nullable|integer', 'after' => 'nullable|integer', 'day' => 'nullable|date', 'q' => 'nullable|string|max:100',
            'kind' => 'nullable|in:text,audio,image,file,meet,files', 'user_id' => 'nullable|integer', 'limit' => 'nullable|integer|min:1|max:200']);
        $rows = $this->svc->messages($c, $v);
        if (empty($v['q']) && empty($v['day']) && empty($v['kind']) && empty($v['before'])) {
            $this->svc->read($c, $r->user());
        }
        $others = DB::table('chat_members')->where('conversation_id', $id)->whereNull('left_at')->where('user_id', '!=', $r->user()->id)->get(['last_read_id', 'last_delivered_id']);
        $read = (int) ($others->min('last_read_id') ?? 0);
        // distribué = arrivé chez tous les autres (lu vaut aussi distribué)
        $delivered = (int) ($others->map(fn ($o) => max((int) $o->last_read_id, (int) $o->last_delivered_id))->min() ?? 0);

        return ['data' => $rows, 'read_up_to' => $read, 'read_by_all' => $read, 'delivered_up_to' => $delivered];
    }

    public function send(Request $r, string $id)
    {
        $c = $this->svc->conversation($id, $r->user());
        $v = $r->validate(['kind' => 'nullable|in:text,audio,file,image,meet', 'body' => 'nullable|string|max:10000', 'reply_to' => 'nullable|integer',
            'file' => 'nullable|file|max:25600', 'duration' => 'nullable|integer|min:0|max:3600', 'meeting_id' => 'nullable|integer']);
        if (($v['kind'] ?? null) === 'meet') {
            return response()->json(['data' => $this->shareMeeting($r, $c, (int) ($v['meeting_id'] ?? 0), $v['body'] ?? null)], 201);
        }

        return response()->json(['data' => $this->svc->send($c, $r->user(), $v, $r->file('file'))], 201);
    }

    // ---------------------------------------------------------------- gros fichiers (vidéos…) envoyés par morceaux

    public function uploadInit(Request $r, string $id)
    {
        $c = $this->svc->conversation($id, $r->user());
        $v = $r->validate(['name' => 'required|string|max:250', 'size' => 'required|integer|min:1|max:'.((int) config('erp.chat.max_upload_mb', 2048) * 1048576),
            'body' => 'nullable|string|max:10000', 'reply_to' => 'nullable|integer'], ['size.max' => 'Fichier trop lourd ('.config('erp.chat.max_upload_mb', 2048).' Mo au plus).']);

        return response()->json(\App\Support\ChunkedUpload::init('chat', $r->user()->id, $v + ['conversation_id' => $c->id]), 201);
    }

    public function uploadChunk(Request $r, string $uid)
    {
        $v = $r->validate(['offset' => 'required|integer|min:0', 'chunk' => 'required|file|max:8192']);

        return \App\Support\ChunkedUpload::append('chat', $uid, $r->user()->id, (int) $v['offset'], $r->file('chunk')->get());
    }

    public function uploadComplete(Request $r, string $uid)
    {
        $done = \App\Support\ChunkedUpload::finish('chat', $uid, $r->user()->id);
        if (! is_array($done)) {
            return $done;
        }
        [$meta, $part] = $done;
        try {
            $c = $this->svc->conversation($meta['conversation_id'], $r->user());

            return response()->json(['data' => $this->svc->send($c, $r->user(), ['kind' => 'file', 'body' => $meta['body'] ?? null, 'reply_to' => $meta['reply_to'] ?? null], null, ['path' => $part, 'name' => $meta['name']])], 201);
        } finally {
            \App\Support\ChunkedUpload::forget('chat', $uid);
        }
    }

    public function forward(Request $r, int $mid)
    {
        $v = $r->validate(['conversation_ids' => 'required|array|min:1|max:20', 'conversation_ids.*' => 'uuid', 'body' => 'nullable|string|max:10000']);

        return ['sent' => $this->svc->forward($mid, $r->user(), $v['conversation_ids'], $v['body'] ?? null)];
    }

    public function edit(Request $r, int $mid)
    {
        $m = DB::table('chat_messages')->where('id', $mid)->where('company_id', app('tenant')->id)->whereNull('deleted_at')->first();
        // Texte, ou légende d'une photo / d'un fichier (comme WhatsApp)
        abort_unless($m && (int) $m->user_id === $r->user()->id && in_array($m->kind, ['text', 'image', 'file'], true), 404);
        $v = $r->validate(['body' => ($m->kind === 'text' ? 'required' : 'nullable').'|string|max:10000']);
        $body = trim((string) ($v['body'] ?? ''));
        DB::table('chat_messages')->where('id', $mid)->update(['body' => $body === '' ? null : $body, 'edited_at' => now(), 'updated_at' => now()]);
        $this->svc->bump($this->svc->memberIds($m->conversation_id));

        return ['ok' => true];
    }

    public function destroy(Request $r, int $mid)
    {
        $m = DB::table('chat_messages')->where('id', $mid)->where('company_id', app('tenant')->id)->first();
        abort_unless($m && (int) $m->user_id === $r->user()->id, 404, 'Ce message n\'existe plus ou n\'est pas le vôtre.');
        if ($m->deleted_at) {
            return response()->noContent(); // déjà supprimé (double clic, autre appareil) : rien à faire
        }
        if ($m->file_path) {
            Storage::disk('local')->delete($m->file_path);
        }
        DB::table('chat_messages')->where('id', $mid)->update(['deleted_at' => now(), 'file_path' => null, 'updated_at' => now()]);
        $this->svc->bump($this->svc->memberIds($m->conversation_id));

        return response()->noContent();
    }

    public function read(Request $r, string $id)
    {
        $this->svc->read($this->svc->conversation($id, $r->user()), $r->user(), $r->integer('last_id') ?: null);

        return ['ok' => true];
    }

    /** Fichiers, médias et liens partagés (une conversation, ou toutes : archive). */
    public function files(Request $r)
    {
        $v = $r->validate(['conv' => 'nullable|uuid', 'type' => 'nullable|in:media,doc,audio,link', 'user_id' => 'nullable|integer', 'from' => 'nullable|date', 'to' => 'nullable|date',
            'q' => 'nullable|string|max:100', 'before' => 'nullable|integer', 'limit' => 'nullable|integer|min:1|max:200', 'counts' => 'boolean']);

        return $this->svc->files($r->user(), $v);
    }

    // ------------------------------------------------------------------ temps réel

    /**
     * Connexion en attente (« long polling ») : répond dès qu'un message, une lecture ou une saisie concerne
     * l'utilisateur, au plus tard après quelques secondes. Fonctionne sur tout hébergement (mutualisé compris),
     * sans serveur WebSocket à faire tourner.
     */
    public function live(Request $r)
    {
        $u = $r->user();
        $v = $r->validate(['rev' => 'nullable|integer', 'conv' => 'nullable|uuid', 'wait' => 'nullable|integer|min:0|max:30', 't' => 'nullable|integer|min:0']);
        $wait = min((int) config('erp.chat.long_poll', 20), (int) ($v['wait'] ?? 20));
        $known = $v['rev'] ?? null;
        $conv = ! empty($v['conv']) ? DB::table('chat_conversations')->where('id', $v['conv'])->where('company_id', app('tenant')->id)->first() : null;
        if ($conv && ! $this->svc->member($conv->id, $u->id)) {
            $conv = null;
        }
        // Nombre de personnes « en train d'écrire » déjà affiché par l'appli : on répond aussi quand il change
        $shown = (int) ($v['t'] ?? 0);
        $others = $conv ? array_diff($this->svc->memberIds($conv->id), [$u->id]) : [];
        $typers = fn () => count(array_filter($others, fn ($id) => \Illuminate\Support\Facades\Cache::has('chat:typing:'.$conv->id.':'.$id)));
        $rev = $this->svc->rev($u->id);
        if ($known !== null && $wait > 0 && $rev === (int) $known && $typers() !== $shown) {
            $wait = 0;
        }
        if ($known !== null && $wait > 0 && $rev === (int) $known) {
            @set_time_limit($wait + 20);
            $until = microtime(true) + $wait;
            if (DB::connection()->getDriverName() !== 'sqlite') {
                DB::disconnect(); // pas de connexion à la base gardée pendant l'attente (hébergements mutualisés)
            }
            while (microtime(true) < $until) {
                usleep(800000);
                $rev = $this->svc->rev($u->id);
                if ($rev !== (int) $known || ($conv && $typers() !== $shown)) {
                    break;
                }
                if (connection_aborted()) {
                    break;
                }
            }
        }
        $changed = $known === null || $rev !== (int) $known;

        return [
            'rev' => $rev,
            'changed' => $changed,
            'unread' => $changed ? $this->svc->unread($u) : null,
            'typing' => $conv ? $this->svc->typers($conv, $u) : [],
            'wait' => (int) config('erp.chat.long_poll', 20),
            // Notifications de l'appli : un nouveau numéro = une notification arrivée (la cloche se recharge)
            'notif' => (int) \Illuminate\Support\Facades\Cache::get('notif:rev:'.$u->id, 0),
        ];
    }

    public function typing(Request $r, string $id)
    {
        $this->svc->typing($this->svc->conversation($id, $r->user()), $r->user());

        return ['ok' => true];
    }

    /** Fond d'écran personnel des conversations (photo) : recadrée et allégée, gardée sur le serveur. */
    public function wallpaper(Request $r)
    {
        $r->validate(['photo' => 'required|file|image|mimes:jpg,jpeg,png,webp|max:10240']);
        $u = $r->user();
        $data = (string) file_get_contents($r->file('photo')->getRealPath());
        $ext = 'jpg';
        if ($src = \App\Support\ImageGuard::open($data)) {
            $w = imagesx($src);
            $h = imagesy($src);
            $k = min(1, 1600 / max($w, $h));
            $dst = imagecreatetruecolor(max(1, (int) ($w * $k)), max(1, (int) ($h * $k)));
            imagecopyresampled($dst, $src, 0, 0, 0, 0, imagesx($dst), imagesy($dst), $w, $h);
            ob_start();
            imagejpeg($dst, null, 82);
            $data = (string) ob_get_clean();
        } else {
            abort(422, 'Image illisible ou trop grande (40 mégapixels au plus).');
        }
        $path = 'chat-wallpapers/'.$u->company_id.'/'.$u->id.'-'.Str::random(12).'.'.$ext;
        Storage::disk('public')->put($path, $data);

        return ['url' => Storage::disk('public')->url($path)];
    }

    // ------------------------------------------------------------------ réunions Yomeet

    /** Planifie une réunion Yomeet avec les membres de la conversation (module Yomeet requis, minutes de la formule). */
    public function meet(Request $r, string $id)
    {
        $c = $this->svc->conversation($id, $r->user());
        abort_unless(app('tenant')->hasModule('visio'), 422, 'Activez le module Yomeet (réunions vidéo) pour lancer une réunion.');
        abort_unless($r->user()->hasPermission('visio.use') || $r->user()->hasPermission('visio.manage'), 403, 'Demandez le droit « Organiser des réunions vidéo » à votre administrateur.');
        $v = $r->validate(['title' => 'nullable|string|max:190', 'starts_at' => 'nullable|date', 'duration_minutes' => 'nullable|integer|between:5,720', 'share' => 'boolean']);
        $req = Request::create('/', 'POST', [
            'title' => $v['title'] ?? (($c->type === 'group' ? $c->name : 'Discussion').' — réunion'),
            'starts_at' => $v['starts_at'] ?? now()->toDateTimeString(), 'duration_minutes' => $v['duration_minutes'] ?? 60,
            'user_ids' => $this->svc->memberIds($c->id), 'send_invites' => false,
        ]);
        $req->setUserResolver(fn () => $r->user());
        $res = app(\App\Modules\Visio\VisioController::class)->store($req);
        $meeting = $res->getData(true)['data'];
        $msg = ($v['share'] ?? false) ? $this->shareMeeting($r, $c, (int) $meeting['id']) : null;

        return response()->json(['data' => $meeting, 'message' => $msg], 201);
    }

    protected function shareMeeting(Request $r, object $c, int $meetingId, ?string $note = null): array
    {
        $m = DB::table('vis_meetings')->where('id', $meetingId)->where('company_id', app('tenant')->id)->first();
        abort_unless($m, 404, 'Réunion introuvable.');
        // Les membres de la conversation sont invités à la réunion
        rescue(fn () => app(\App\Modules\Visio\VisioService::class)->syncInvitees(\App\Modules\Visio\Models\Meeting::find($m->id), $this->svc->memberIds($c->id), []), null, false);

        return $this->svc->send($c, $r->user(), ['kind' => 'meet', 'body' => $m->title, 'meta' => ['meeting_id' => (int) $m->id, 'code' => $m->code, 'title' => $m->title,
            'starts_at' => $m->starts_at, 'duration_minutes' => (int) $m->duration_minutes, 'url' => url('/visio/'.$m->code), 'note' => $note]]);
    }

    /** Rejoindre une réunion partagée dans la conversation (lien personnel). */
    public function joinMeet(Request $r, int $mid)
    {
        $msg = DB::table('chat_messages')->where('id', $mid)->where('company_id', app('tenant')->id)->where('kind', 'meet')->whereNull('deleted_at')->first();
        abort_unless($msg, 404);
        $this->svc->conversation($msg->conversation_id, $r->user());
        $meta = json_decode((string) $msg->meta, true) ?: [];
        $meeting = \App\Modules\Visio\Models\Meeting::find($meta['meeting_id'] ?? 0);
        abort_unless($meeting, 404, 'Réunion supprimée.');
        $p = app(\App\Modules\Visio\VisioService::class)->participantFor($meeting, $r->user());

        return ['url' => $meeting->roomUrl($p->token), 'title' => $meeting->title, 'status' => $meeting->status];
    }

    /** Fichier d'un message (lien signé, valable quelques heures : lecteur audio et images du navigateur). */
    public function file(Request $r, int $id)
    {
        $m = DB::table('chat_messages')->where('id', $id)->whereNull('deleted_at')->first();
        abort_unless($m && $m->file_path && Storage::disk('local')->exists($m->file_path), 404);
        // Photos, vidéos, audios et PDF s'affichent dans l'appli (lecture progressive : le serveur accepte les plages d'octets)
        $mime = (string) $m->mime;
        $inline = (bool) preg_match('#^(image/(jpeg|png|gif|webp)|video/(mp4|webm|ogg|quicktime)|audio/[a-z0-9.+-]+|application/pdf)$#', $mime);

        $name = str_replace(['"', "\r", "\n"], '', (string) $m->file_name);

        return \App\Support\FastFile::response($r, Storage::disk('local')->path($m->file_path), [
            // Tout ce qui n'est pas photo, vidéo, audio ou PDF part en pièce jointe, sans être interprété par le navigateur
            'Content-Type' => $inline ? $mime : 'application/octet-stream',
            'Content-Disposition' => ($inline ? 'inline' : 'attachment').'; filename="'.$name.'"; filename*=UTF-8\'\''.rawurlencode($name),
            'Cache-Control' => 'private, max-age=43200', 'X-Content-Type-Options' => 'nosniff',
        ], 'chat'.$m->id.'-'.$m->file_size);
    }

    // ------------------------------------------------------------------ entre entreprises

    protected function x(callable $fn)
    {
        try {
            return $fn(app(ExternalChat::class));
        } catch (\DomainException $e) {
            abort(422, $e->getMessage());
        }
    }

    protected function xUser(Request $r): \App\Models\User
    {
        $u = $r->user();
        abort_unless($u->xchat, 403, 'Votre administrateur ne vous a pas ouvert la messagerie entre entreprises.');

        return $u;
    }

    public function xStatus(Request $r)
    {
        $u = $r->user();
        $why = ExternalChat::unavailable();
        $unread = 0;
        if (! $why && $u->xchat) {
            $unread = (int) \Illuminate\Support\Facades\Cache::remember('xchat-unread-'.$u->id, 30, fn () => rescue(fn () => app(ExternalChat::class)->call($u, 'unread')['total'] ?? 0, 0, false));
        }

        return ['available' => $why === null, 'reason' => $why, 'enabled' => (bool) $u->xchat, 'admin' => $u->hasPermission('core.users.manage'), 'unread' => $unread];
    }

    public function xSettings(Request $r)
    {
        return ['data' => \App\Models\User::where('company_id', $r->user()->company_id)->where('is_active', true)->orderBy('name')->get(['id', 'name', 'job_title', 'xchat'])
            ->map(fn ($u) => ['id' => $u->id, 'name' => $u->name, 'job_title' => $u->job_title, 'xchat' => (bool) $u->xchat])->all(),
            'available' => ExternalChat::unavailable() === null, 'reason' => ExternalChat::unavailable()];
    }

    public function xSaveSettings(Request $r)
    {
        $v = $r->validate(['user_ids' => 'present|array|max:2000', 'user_ids.*' => 'integer']);
        $cid = (int) $r->user()->company_id;
        $ids = \App\Models\User::where('company_id', $cid)->whereIn('id', $v['user_ids'])->pluck('id')->all();
        // Rien n'est enregistré si le relais refuse : l'administrateur voit pourquoi
        return $this->x(function (ExternalChat $x) use ($cid, $ids, $r) {
            $before = \App\Models\User::where('company_id', $cid)->where('xchat', true)->pluck('id')->all();
            \App\Models\User::where('company_id', $cid)->update(['xchat' => false]);
            \App\Models\User::where('company_id', $cid)->whereIn('id', $ids)->update(['xchat' => true]);
            try {
                $res = $x->sync($cid, (string) ($r->user()->company?->name ?? config('erp.name')));
            } catch (\DomainException $e) {
                \App\Models\User::where('company_id', $cid)->update(['xchat' => false]);
                \App\Models\User::where('company_id', $cid)->whereIn('id', $before)->update(['xchat' => true]);
                throw $e;
            }

            return ['enabled' => count($ids), 'synced' => $res['synced'] ?? count($ids)];
        });
    }

    public function xPeople(Request $r)
    {
        $u = $this->xUser($r);
        $v = $r->validate(['q' => 'nullable|string|max:100']);

        return $this->x(fn ($x) => $x->call($u, 'directory', ['q' => $v['q'] ?? null]));
    }

    public function xList(Request $r)
    {
        $u = $this->xUser($r);

        return $this->x(fn ($x) => $x->call($u, 'list'));
    }

    public function xOpen(Request $r)
    {
        $u = $this->xUser($r);
        $v = $r->validate(['member_id' => 'required|integer']);

        return $this->x(fn ($x) => $x->call($u, 'open', ['member_id' => (int) $v['member_id']]));
    }

    public function xMessages(Request $r, string $id)
    {
        $u = $this->xUser($r);
        $v = $r->validate(['after' => 'nullable|integer|min:0']);
        \Illuminate\Support\Facades\Cache::forget('xchat-unread-'.$u->id);

        return $this->x(fn ($x) => $x->call($u, 'messages', ['conversation_id' => $id] + (isset($v['after']) ? ['after' => (int) $v['after']] : [])));
    }

    public function xSend(Request $r, string $id)
    {
        $u = $this->xUser($r);
        $v = $r->validate(['body' => 'required|string|max:4000']);

        return response()->json($this->x(fn ($x) => $x->call($u, 'send', ['conversation_id' => $id, 'body' => $v['body']])), 201);
    }
}
