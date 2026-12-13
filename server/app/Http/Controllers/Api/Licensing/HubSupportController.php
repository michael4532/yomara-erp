<?php

namespace App\Http\Controllers\Api\Licensing;

use App\Http\Controllers\Api\SupportController as S;
use App\Http\Controllers\Controller;
use App\Licensing\LicenseAuth;
use App\Models\License;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;

/**
 * Plateforme Yomara : support pour une installation chez le client, identifiée par sa licence.
 * Les conversations sont rangées sous la société « licence » : l'éditeur les voit dans Support clients comme les autres,
 * et reçoit les mêmes alertes (push + e-mail).
 */
class HubSupportController extends Controller
{
    protected function license(Request $r): License
    {
        abort_unless(config('erp.mode') === 'saas', 404);
        [$l, $why] = LicenseAuth::resolve($r, 'Support réservé aux installations enregistrées : activez d\'abord la licence gratuite de cette installation.');
        abort_unless($l && $l->company, 403, (string) $why);
        $l->forceFill(['last_seen_at' => now(), 'last_ip' => $r->ip()])->save();

        return $l;
    }

    protected function via(License $l): string
    {
        $host = parse_url((string) $l->install_url, PHP_URL_HOST);

        return 'Installation '.($host ?: 'chez le client');
    }

    protected function author(Request $r): array
    {
        $d = $r->validate(['author' => 'required|string|max:120', 'author_email' => 'nullable|email|max:160', 'client_user_id' => 'nullable|integer']);

        return ['author' => strip_tags($d['author']), 'author_email' => $d['author_email'] ?? null, 'client_user_id' => $d['client_user_id'] ?? null];
    }

    protected function conv(License $l, int $id)
    {
        $c = DB::table('support_conversations')->where('company_id', $l->company_id)->where('id', $id)->first();
        abort_unless($c, 404);

        return $c;
    }

    protected function name(License $l): string
    {
        return (string) ($l->company->name ?? 'Installation');
    }

    public function status(Request $r)
    {
        $l = $this->license($r);
        $q = fn () => DB::table('support_conversations')->where('company_id', $l->company_id);

        return [
            'unread' => (int) $q()->sum('unread_company'),
            'open' => $q()->where('status', '!=', 'closed')->count(),
            'hours' => \App\Models\PlatformSetting::get('support.hours', 'Lundi au vendredi, 8 h – 18 h (GMT)'),
            'data' => collect(S::listFor($l->company_id))->filter(fn ($c) => $c['unread'] > 0)->values(),
        ];
    }

    public function index(Request $r)
    {
        return ['data' => S::listFor($this->license($r)->company_id)];
    }

    public function store(Request $r)
    {
        $l = $this->license($r);
        $d = $r->validate(S::storeRules());
        $a = $this->author($r);
        $label = $a['author'].($a['author_email'] ? ' ('.$a['author_email'].')' : '');
        $id = S::open($l->company_id, null, $d, $a, $this->name($l), $label, $this->via($l));

        return response()->json(['data' => S::row(DB::table('support_conversations')->find($id)), 'messages' => S::messages($id)], 201);
    }

    public function show(Request $r, int $id)
    {
        $l = $this->license($r);
        $c = $this->conv($l, $id);
        if ($c->unread_company > 0) {
            DB::table('support_conversations')->where('id', $id)->update(['unread_company' => 0]);
        }

        return ['data' => S::row($this->conv($l, $id)), 'messages' => S::messages($id, (int) $r->input('after', 0))];
    }

    public function reply(Request $r, int $id)
    {
        $l = $this->license($r);
        $c = $this->conv($l, $id);
        $d = $r->validate(['body' => 'required|string|max:5000']);
        $a = $this->author($r);
        S::companyReply($c, null, $d['body'], $a, $this->name($l), $a['author'], $this->via($l));

        return ['data' => S::row($this->conv($l, $id)), 'messages' => S::messages($id, (int) $r->input('after', 0))];
    }

    public function close(Request $r, int $id)
    {
        $l = $this->license($r);
        $this->conv($l, $id);
        $d = $r->validate(['rating' => 'nullable|integer|min:1|max:5']);
        DB::table('support_conversations')->where('id', $id)->update(['status' => 'closed', 'rating' => $d['rating'] ?? null, 'updated_at' => now()]);

        return ['data' => S::row($this->conv($l, $id))];
    }
}
