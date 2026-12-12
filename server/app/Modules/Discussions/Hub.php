<?php

namespace App\Modules\Discussions;

use Illuminate\Support\Facades\DB;
use Illuminate\Support\Str;

/**
 * Relais de la messagerie entre entreprises (plateforme Yomara). Chaque personne joignable est identifiée par
 * son origine (société de la plateforme ou installation sous licence) et son identifiant sur ce serveur.
 * Seuls les employés ouverts par leur administrateur sont envoyés ici, avec leur nom, fonction et entreprise.
 */
class Hub
{
    public const OPS = ['sync', 'directory', 'list', 'open', 'messages', 'send', 'unread'];

    /** Point d'entrée unique : société de la plateforme (appel direct) ou installation (appel signé par sa licence). */
    public function handle(string $type, int $origin, string $company, array $in): array
    {
        $op = (string) ($in['op'] ?? '');
        if (! in_array($op, self::OPS, true)) {
            throw new \DomainException('Opération inconnue.');
        }
        $company = mb_substr(trim($company) ?: 'Entreprise', 0, 160);
        if ($op === 'sync') {
            return ['synced' => $this->sync($type, $origin, $company, (array) ($in['members'] ?? []))];
        }
        $me = $this->me($type, $origin, $company, (array) ($in['me'] ?? []));

        return match ($op) {
            'directory' => ['data' => $this->directory($me, isset($in['q']) ? (string) $in['q'] : null)],
            'list' => ['data' => $this->list($me)],
            'open' => ['data' => $this->open($me, (int) ($in['member_id'] ?? 0))],
            'messages' => $this->messages($me, (string) ($in['conversation_id'] ?? ''), isset($in['after']) ? (int) $in['after'] : null),
            'send' => ['data' => $this->send($me, (string) ($in['conversation_id'] ?? ''), (string) ($in['body'] ?? ''))],
            'unread' => ['total' => $this->unread($me)],
        };
    }

    /** Liste complète des employés ouverts par une entreprise : les autres ne sont plus joignables. */
    public function sync(string $type, int $origin, string $company, array $members): int
    {
        $keep = [];
        foreach (array_slice($members, 0, 2000) as $m) {
            $id = (int) ($m['id'] ?? 0);
            $name = trim((string) ($m['name'] ?? ''));
            if ($id <= 0 || $name === '') {
                continue;
            }
            $keep[] = $id;
            DB::table('xc_members')->updateOrInsert(['origin_type' => $type, 'origin_id' => $origin, 'local_user_id' => $id], [
                'company_name' => $company, 'name' => mb_substr($name, 0, 160), 'job_title' => isset($m['job_title']) ? mb_substr((string) $m['job_title'], 0, 120) : null,
                'active' => true, 'updated_at' => now(), 'created_at' => now(),
            ]);
        }
        DB::table('xc_members')->where('origin_type', $type)->where('origin_id', $origin)->whereNotIn('local_user_id', $keep ?: [0])->update(['active' => false, 'updated_at' => now()]);
        // Le nom de l'entreprise suit celui du serveur d'origine
        DB::table('xc_members')->where('origin_type', $type)->where('origin_id', $origin)->update(['company_name' => $company]);

        return count($keep);
    }

    /** La personne qui appelle (son serveur a vérifié qu'elle est ouverte à la messagerie entre entreprises). */
    public function me(string $type, int $origin, string $company, array $me): object
    {
        $id = (int) ($me['id'] ?? 0);
        $name = trim((string) ($me['name'] ?? ''));
        if ($id <= 0 || $name === '') {
            throw new \DomainException('Utilisateur manquant.');
        }
        DB::table('xc_members')->updateOrInsert(['origin_type' => $type, 'origin_id' => $origin, 'local_user_id' => $id], [
            'company_name' => $company, 'name' => mb_substr($name, 0, 160), 'job_title' => isset($me['job_title']) ? mb_substr((string) $me['job_title'], 0, 120) : null,
            'active' => true, 'last_seen_at' => now(), 'updated_at' => now(), 'created_at' => now(),
        ]);

        return DB::table('xc_members')->where('origin_type', $type)->where('origin_id', $origin)->where('local_user_id', $id)->first();
    }

    protected function person(object $m): array
    {
        return ['member_id' => (int) $m->id, 'name' => $m->name, 'job_title' => $m->job_title, 'company' => $m->company_name, 'active' => (bool) $m->active,
            'online' => $m->last_seen_at && now()->subMinutes(5)->lt($m->last_seen_at)];
    }

    /** Annuaire : personnes des autres entreprises, par nom, fonction ou entreprise. */
    public function directory(object $me, ?string $q): array
    {
        $rows = DB::table('xc_members')->where('active', true)
            ->where(fn ($w) => $w->where('origin_type', '!=', $me->origin_type)->orWhere('origin_id', '!=', $me->origin_id));
        $q = trim((string) $q);
        if ($q !== '') {
            $like = '%'.str_replace(['%', '_'], ['\%', '\_'], mb_strtolower($q)).'%';
            $rows->where(fn ($w) => $w->whereRaw('lower(name) like ?', [$like])->orWhereRaw('lower(company_name) like ?', [$like])->orWhereRaw('lower(coalesce(job_title, \'\')) like ?', [$like]));
        }

        return $rows->orderBy('company_name')->orderBy('name')->limit(100)->get()->map(fn ($m) => $this->person($m))->all();
    }

    protected function conv(object $me, string $id): object
    {
        $c = Str::isUuid($id) ? DB::table('xc_conversations')->where('id', $id)->first() : null;
        if (! $c || ($c->a_member_id != $me->id && $c->b_member_id != $me->id)) {
            throw new \DomainException('Conversation introuvable.');
        }

        return $c;
    }

    protected function row(object $me, object $c): array
    {
        $mine = $c->a_member_id == $me->id ? 'a' : 'b';
        $other = DB::table('xc_members')->where('id', $mine === 'a' ? $c->b_member_id : $c->a_member_id)->first();
        $read = (int) $c->{$mine.'_read_id'};

        return ['id' => $c->id, 'with' => $other ? $this->person($other) : null, 'last_text' => $c->last_text, 'last_message_at' => $c->last_message_at ? \Illuminate\Support\Carbon::parse($c->last_message_at)->toIso8601String() : null,
            'unread' => DB::table('xc_messages')->where('conversation_id', $c->id)->where('member_id', '!=', $me->id)->where('id', '>', $read)->count()];
    }

    public function list(object $me): array
    {
        return DB::table('xc_conversations')->where(fn ($w) => $w->where('a_member_id', $me->id)->orWhere('b_member_id', $me->id))
            ->orderByRaw('coalesce(last_message_at, created_at) desc')->limit(300)->get()->map(fn ($c) => $this->row($me, $c))->all();
    }

    public function open(object $me, int $otherId): array
    {
        $o = DB::table('xc_members')->where('id', $otherId)->where('active', true)->first();
        if (! $o || $o->id == $me->id || ($o->origin_type === $me->origin_type && (int) $o->origin_id === (int) $me->origin_id)) {
            throw new \DomainException('Cette personne n\'est pas joignable par la messagerie entre entreprises.');
        }
        [$a, $b] = $me->id < $o->id ? [$me->id, $o->id] : [$o->id, $me->id];
        $c = DB::table('xc_conversations')->where('a_member_id', $a)->where('b_member_id', $b)->first();
        if (! $c) {
            $id = (string) Str::uuid();
            DB::table('xc_conversations')->insert(['id' => $id, 'a_member_id' => $a, 'b_member_id' => $b, 'created_at' => now(), 'updated_at' => now()]);
            $c = DB::table('xc_conversations')->where('id', $id)->first();
        }

        return $this->row($me, $c);
    }

    /** Messages (les 100 derniers, ou ceux après « after ») ; marque la conversation comme lue. */
    public function messages(object $me, string $id, ?int $after): array
    {
        $c = $this->conv($me, $id);
        $mine = $c->a_member_id == $me->id ? 'a' : 'b';
        $q = DB::table('xc_messages')->where('conversation_id', $c->id);
        $rows = $after !== null ? $q->where('id', '>', $after)->orderBy('id')->limit(200)->get() : $q->orderByDesc('id')->limit(100)->get()->reverse()->values();
        $last = (int) DB::table('xc_messages')->where('conversation_id', $c->id)->max('id');
        if ($last > (int) $c->{$mine.'_read_id'}) {
            DB::table('xc_conversations')->where('id', $c->id)->update([$mine.'_read_id' => $last]);
        }
        $otherRead = (int) $c->{($mine === 'a' ? 'b' : 'a').'_read_id'};

        return ['conversation' => $this->row($me, DB::table('xc_conversations')->where('id', $c->id)->first()),
            'data' => $rows->map(fn ($m) => ['id' => (int) $m->id, 'mine' => $m->member_id == $me->id, 'body' => $m->body,
                'created_at' => \Illuminate\Support\Carbon::parse($m->created_at)->toIso8601String(), 'read' => $m->member_id == $me->id && $m->id <= $otherRead])->all()];
    }

    public function send(object $me, string $id, string $body): array
    {
        $c = $this->conv($me, $id);
        $body = trim($body);
        if ($body === '' || mb_strlen($body) > 4000) {
            throw new \DomainException('Message vide ou trop long (4 000 caractères au plus).');
        }
        $other = DB::table('xc_members')->where('id', $c->a_member_id == $me->id ? $c->b_member_id : $c->a_member_id)->first();
        if (! $other || ! $other->active) {
            throw new \DomainException('Cette personne n\'est plus joignable par la messagerie entre entreprises.');
        }
        $mid = DB::table('xc_messages')->insertGetId(['conversation_id' => $c->id, 'member_id' => $me->id, 'body' => $body, 'created_at' => now()]);
        $mine = $c->a_member_id == $me->id ? 'a' : 'b';
        DB::table('xc_conversations')->where('id', $c->id)->update(['last_message_at' => now(), 'last_text' => mb_substr($body, 0, 200), $mine.'_read_id' => $mid, 'updated_at' => now()]);

        return ['id' => $mid, 'mine' => true, 'body' => $body, 'created_at' => now()->toIso8601String(), 'read' => false];
    }

    public function unread(object $me): int
    {
        $total = 0;
        foreach (DB::table('xc_conversations')->where(fn ($w) => $w->where('a_member_id', $me->id)->orWhere('b_member_id', $me->id))->get() as $c) {
            $read = (int) ($c->a_member_id == $me->id ? $c->a_read_id : $c->b_read_id);
            $total += DB::table('xc_messages')->where('conversation_id', $c->id)->where('member_id', '!=', $me->id)->where('id', '>', $read)->count();
        }

        return $total;
    }
}
