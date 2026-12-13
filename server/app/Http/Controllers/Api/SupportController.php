<?php

namespace App\Http\Controllers\Api;

use App\Http\Controllers\Controller;
use App\Models\User;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;

/**
 * Support client (gratuit) : chat en direct entre une société et l'éditeur.
 * La société désigne les personnes autorisées à contacter le support ; les administrateurs le sont toujours.
 */
class SupportController extends Controller
{
    public const CATEGORIES = ['question' => 'Question', 'bug' => 'Problème / bug', 'billing' => 'Abonnement et paiement', 'feature' => 'Suggestion', 'training' => 'Formation'];

    public static function contacts(): array
    {
        return array_values(array_map('intval', (array) data_get(app('tenant')->settings, 'support_contacts', [])));
    }

    public static function contactsOf($company): array
    {
        return array_values(array_map('intval', (array) data_get($company->settings, 'support_contacts', [])));
    }

    public static function allowed(User $u): bool
    {
        return $u->is_super_admin || $u->hasPermission('core.settings.manage') || in_array($u->id, self::contacts(), true);
    }

    protected function guard(Request $r): void
    {
        abort_unless(self::allowed($r->user()), 403, 'Votre administrateur ne vous a pas désigné pour contacter le support.');
    }

    protected function conv(int $id)
    {
        $c = DB::table('support_conversations')->where('company_id', app('tenant')->id)->where('id', $id)->first();
        abort_unless($c, 404);

        return $c;
    }

    public static function row(object $c, bool $platform = false): array
    {
        $last = DB::table('support_messages')->where('conversation_id', $c->id)->orderByDesc('id')->first(['body', 'from_platform', 'created_at']);
        $user = $c->user_id ? User::withoutGlobalScopes()->whereKey($c->user_id)->value('name') : null;
        $first = $c->user_id ? null : self::meta(DB::table('support_messages')->where('conversation_id', $c->id)->orderBy('id')->value('meta'));

        return [
            'id' => $c->id, 'subject' => $c->subject, 'category' => $c->category, 'category_label' => self::CATEGORIES[$c->category] ?? $c->category,
            'priority' => $c->priority, 'status' => $c->status, 'rating' => $c->rating,
            'unread' => (int) ($platform ? $c->unread_platform : $c->unread_company),
            'last_message' => $last ? mb_substr($last->body, 0, 140) : null, 'last_from_platform' => (bool) ($last->from_platform ?? false),
            'last_message_at' => $c->last_message_at ? \Illuminate\Support\Carbon::parse($c->last_message_at)->toIso8601String() : null,
            'created_at' => \Illuminate\Support\Carbon::parse($c->created_at)->toIso8601String(),
            'user' => $user ?? ($first['author'] ?? null),
            'client_user_id' => $first['client_user_id'] ?? null,
        ];
    }

    protected static function meta($json): array
    {
        return is_string($json) ? (array) json_decode($json, true) : [];
    }

    public static function messages(int $convId, int $after = 0): array
    {
        $rows = DB::table('support_messages')->where('conversation_id', $convId)->where('id', '>', $after)->orderBy('id')->limit(500)->get();
        $names = User::withoutGlobalScopes()->whereIn('id', $rows->pluck('user_id')->filter()->unique())->pluck('name', 'id');

        return $rows->map(function ($m) use ($names) {
            // Message venu d'une installation chez le client : l'auteur est un utilisateur de son serveur
            $meta = $m->user_id || $m->from_platform ? [] : self::meta($m->meta);

            return ['id' => $m->id, 'body' => $m->body, 'from_platform' => (bool) $m->from_platform,
                'author' => $m->from_platform ? 'Support Yomara' : ($names[$m->user_id] ?? ($meta['author'] ?? 'Utilisateur')),
                'mine_user_id' => $m->user_id ?? ($meta['client_user_id'] ?? null), 'created_at' => \Illuminate\Support\Carbon::parse($m->created_at)->toIso8601String()];
        })->all();
    }

    // ------------------------------------------------------------------ installation chez le client : support relayé par la plateforme

    /** Installation sous licence : les demandes partent au support Yomara (plateforme), pas chez soi. */
    public static function viaHub(): bool
    {
        return config('erp.mode') !== 'saas' && (bool) \App\Licensing\LicenseClient::key();
    }

    protected function hub(string $path, array $data = []): array
    {
        try {
            $res = \App\Licensing\LicenseClient::hub('POST', 'support/'.$path, $data);
        } catch (\RuntimeException $e) {
            abort(422, $e->getMessage());
        }
        Cache::forget('support-hub-status');

        return $res;
    }

    protected static function author(Request $r): array
    {
        $u = $r->user();

        return ['author' => $u->name, 'author_email' => $u->email, 'client_user_id' => $u->id];
    }

    /** Compteurs du support Yomara pour cette installation (mis en cache 1 min : le bouton interroge souvent). */
    public static function hubStatus(bool $fresh = false): array
    {
        if ($fresh) {
            Cache::forget('support-hub-status');
        }

        return Cache::remember('support-hub-status', 60, fn () => rescue(fn () => \App\Licensing\LicenseClient::hub('POST', 'support/status'), ['unread' => 0, 'open' => 0, 'data' => []], false));
    }

    /**
     * La plateforme a signalé une réponse du support : prévenir (notification + push) l'auteur de chaque conversation
     * qui a de nouveaux messages non lus.
     */
    public static function hubPoked(): void
    {
        $st = self::hubStatus(true);
        foreach ((array) ($st['data'] ?? []) as $c) {
            $unread = (int) ($c['unread'] ?? 0);
            $uid = (int) ($c['client_user_id'] ?? 0);
            $key = 'support-hub-notified:'.($c['id'] ?? 0);
            if ($unread <= 0) {
                Cache::forget($key);

                continue;
            }
            if (! $uid || (int) Cache::get($key, 0) >= $unread) {
                continue;
            }
            Cache::put($key, $unread, now()->addDays(30));
            $u = User::withoutGlobalScopes()->find($uid);
            if ($u) {
                rescue(fn () => \App\Models\AppNotification::send((int) $u->company_id, [$u->id], 'support', 'Le support Yomara vous a répondu', ($c['subject'] ?? '').' — '.($c['last_message'] ?? ''), 'support', (string) $c['id']), null, false);
            }
        }
    }

    // ------------------------------------------------------------------ actions

    /** Badge et droits, appelé régulièrement par le bouton Support. */
    public function status(Request $r)
    {
        $ok = self::allowed($r->user());
        $hub = $ok && self::viaHub() ? self::hubStatus() : null;

        return [
            'allowed' => $ok,
            'unread' => $ok ? ($hub ? (int) ($hub['unread'] ?? 0) : (int) DB::table('support_conversations')->where('company_id', app('tenant')->id)->sum('unread_company')) : 0,
            'open' => $ok ? ($hub ? (int) ($hub['open'] ?? 0) : DB::table('support_conversations')->where('company_id', app('tenant')->id)->where('status', '!=', 'closed')->count()) : 0,
            'contacts' => self::contacts(),
            'can_manage' => $r->user()->hasPermission('core.settings.manage'),
            'categories' => self::CATEGORIES,
            'hours' => $hub['hours'] ?? \App\Models\PlatformSetting::get('support.hours', 'Lundi au vendredi, 8 h – 18 h (GMT)'),
        ];
    }

    public function index(Request $r)
    {
        $this->guard($r);
        if (self::viaHub()) {
            return $this->hub('list');
        }

        return ['data' => self::listFor(app('tenant')->id)];
    }

    public static function listFor(int $companyId): array
    {
        $rows = DB::table('support_conversations')->where('company_id', $companyId)->orderByRaw("status = 'closed'")->orderByDesc('last_message_at')->limit(100)->get();

        return $rows->map(fn ($c) => self::row($c))->values()->all();
    }

    public function store(Request $r)
    {
        $this->guard($r);
        $d = $r->validate(self::storeRules());
        if (self::viaHub()) {
            return response()->json($this->hub('conversations', $d + self::author($r)), 201);
        }
        $u = $r->user();
        $id = self::open(app('tenant')->id, $u->id, $d, [], app('tenant')->name, $u->name);

        return response()->json(['data' => self::row(DB::table('support_conversations')->find($id)), 'messages' => self::messages($id)], 201);
    }

    public static function storeRules(): array
    {
        return ['subject' => 'required|string|max:160', 'body' => 'required|string|max:5000', 'category' => 'nullable|in:'.implode(',', array_keys(self::CATEGORIES)),
            'priority' => 'nullable|in:low,normal,high,urgent', 'context' => 'nullable|array'];
    }

    /** Nouvelle conversation + premier message, et alerte des super administrateurs (push + e-mail). */
    public static function open(int $companyId, ?int $userId, array $d, array $meta, string $companyName, string $authorName, string $via = 'ERP en ligne'): int
    {
        $id = DB::table('support_conversations')->insertGetId(['company_id' => $companyId, 'user_id' => $userId, 'subject' => strip_tags($d['subject']),
            'category' => $d['category'] ?? 'question', 'priority' => $d['priority'] ?? 'normal', 'status' => 'open', 'unread_platform' => 1,
            'last_message_at' => now(), 'created_at' => now(), 'updated_at' => now()]);
        self::insert($id, $userId, false, $d['body'], $meta + ['context' => array_slice((array) ($d['context'] ?? []), 0, 10)]);
        \App\Support\AdminAlerts::support($id, $companyName, $authorName, strip_tags($d['subject']), $d['body'], true, $d['priority'] ?? 'normal', self::CATEGORIES[$d['category'] ?? 'question'] ?? null, $via);

        return $id;
    }

    /** Message d'une société dans une conversation existante, et alerte des super administrateurs. */
    public static function companyReply(object $c, ?int $userId, string $body, array $meta, string $companyName, string $authorName, string $via = 'ERP en ligne'): void
    {
        self::insert($c->id, $userId, false, $body, $meta);
        DB::table('support_conversations')->where('id', $c->id)->update(['status' => 'open', 'unread_platform' => DB::raw('unread_platform + 1'), 'last_message_at' => now(), 'updated_at' => now()]);
        \App\Support\AdminAlerts::support($c->id, $companyName, $authorName, (string) $c->subject, $body, false, $c->priority, null, $via);
    }

    public function show(Request $r, int $id)
    {
        $this->guard($r);
        if (self::viaHub()) {
            return $this->hub("conversations/{$id}", ['after' => (int) $r->query('after', 0)]);
        }
        $c = $this->conv($id);
        $after = (int) $r->query('after', 0);
        if ($c->unread_company > 0) {
            DB::table('support_conversations')->where('id', $id)->update(['unread_company' => 0]);
        }

        return ['data' => self::row($this->conv($id)), 'messages' => self::messages($id, $after)];
    }

    public function reply(Request $r, int $id)
    {
        $this->guard($r);
        $d = $r->validate(['body' => 'required|string|max:5000']);
        if (self::viaHub()) {
            return $this->hub("conversations/{$id}/messages", ['body' => $d['body'], 'after' => (int) $r->input('after', 0)] + self::author($r));
        }
        $c = $this->conv($id);
        self::companyReply($c, $r->user()->id, $d['body'], [], app('tenant')->name, $r->user()->name);

        return ['data' => self::row($this->conv($id)), 'messages' => self::messages($id, (int) $r->input('after', 0))];
    }

    public function close(Request $r, int $id)
    {
        $this->guard($r);
        $d = $r->validate(['rating' => 'nullable|integer|min:1|max:5']);
        if (self::viaHub()) {
            return $this->hub("conversations/{$id}/close", $d);
        }
        $this->conv($id);
        DB::table('support_conversations')->where('id', $id)->update(['status' => 'closed', 'rating' => $d['rating'] ?? null, 'updated_at' => now()]);

        return ['data' => self::row($this->conv($id))];
    }

    public function setContacts(Request $r)
    {
        abort_unless($r->user()->hasPermission('core.settings.manage'), 403);
        $d = $r->validate(['user_ids' => 'present|array|max:50', 'user_ids.*' => 'integer']);
        $ids = User::where('company_id', app('tenant')->id)->whereIn('id', $d['user_ids'])->pluck('id')->map(fn ($x) => (int) $x)->values()->all();
        $c = app('tenant');
        $c->settings = array_merge((array) $c->settings, ['support_contacts' => $ids]);
        $c->save();

        return ['contacts' => $ids];
    }

    public static function insert(int $convId, ?int $userId, bool $platform, string $body, array $meta = []): int
    {
        $companyId = DB::table('support_conversations')->where('id', $convId)->value('company_id');

        return DB::table('support_messages')->insertGetId(['conversation_id' => $convId, 'company_id' => $companyId, 'user_id' => $userId, 'from_platform' => $platform,
            'body' => trim(strip_tags($body)), 'meta' => $meta ? json_encode($meta) : null, 'created_at' => now(), 'updated_at' => now()]);
    }
}
