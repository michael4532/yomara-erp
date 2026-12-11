<?php

namespace App\Modules\SitesConnectes;

use App\Models\AppNotification;
use App\Models\Company;
use App\Models\User;
use App\Modules\SitesConnectes\Models\ConnectedSite;
use App\Modules\SitesConnectes\Models\SiteForm;
use Illuminate\Http\Request;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Str;

/** Collecte des sites connectés (script ou API) et statistiques. */
class SiteTracker
{
    public static function normalizeDomain(string $d): string
    {
        $d = strtolower(trim($d));
        $d = preg_replace('#^[a-z]+://#', '', $d);
        $d = preg_replace('#[/?:\#].*$#', '', $d);

        return preg_replace('/^www\./', '', $d);
    }

    /** Le site est-il bien celui qui envoie ? (Origin / Referer = domaine déclaré ou sous-domaine ; localhost en test). */
    public static function originAllowed(ConnectedSite $s, Request $r): bool
    {
        $src = $r->headers->get('Origin') ?: $r->headers->get('Referer');
        if (! $src) {
            return false;
        }
        $host = self::normalizeDomain((string) parse_url($src, PHP_URL_HOST) ?: $src);

        return $host === $s->domain || str_ends_with($host, '.'.$s->domain);
    }

    /** Site actif d'une société dont le module est ouvert ; la société devient le contexte courant. */
    public static function site(string $key): ?ConnectedSite
    {
        $s = ConnectedSite::withoutGlobalScopes()->where('public_key', $key)->where('active', true)->first();
        if (! $s) {
            return null;
        }
        $c = Company::find($s->company_id);
        if (! $c || $c->status === 'suspended' || ! $c->hasModule('sites_connectes')) {
            return null;
        }
        app()->instance('tenant', $c);

        return ConnectedSite::find($s->id);
    }

    public static function device(?string $ua): string
    {
        $ua = strtolower((string) $ua);

        return match (true) {
            str_contains($ua, 'ipad') || str_contains($ua, 'tablet') => 'tablet',
            str_contains($ua, 'mobi') || str_contains($ua, 'android') || str_contains($ua, 'iphone') => 'mobile',
            default => 'desktop',
        };
    }

    public static function isBot(?string $ua): bool
    {
        return (bool) preg_match('/bot|crawl|spider|slurp|preview|lighthouse|headless|curl|wget|python|monitor/i', (string) $ua);
    }

    public function hit(ConnectedSite $s, array $d, Request $r): void
    {
        if (self::isBot($r->userAgent())) {
            return;
        }
        $path = '/'.ltrim(Str::limit((string) ($d['p'] ?? '/'), 480, ''), '/');
        $path = preg_replace('/[?#].*$/', '', $path) ?: '/';
        $ref = isset($d['r']) && $d['r'] !== '' ? self::normalizeDomain((string) parse_url((string) $d['r'], PHP_URL_HOST)) : null;
        if ($ref === $s->domain || ($ref && str_ends_with($ref, '.'.$s->domain))) {
            $ref = null; // navigation interne
        }
        $visitor = isset($d['v']) && preg_match('/^[A-Za-z0-9_-]{8,40}$/', (string) $d['v']) ? substr((string) $d['v'], 0, 32) : substr(sha1($r->ip().'|'.$r->userAgent().'|'.now()->toDateString()), 0, 32);
        parse_str((string) parse_url('?'.ltrim((string) ($d['q'] ?? ''), '?'), PHP_URL_QUERY), $q);
        DB::table('sc_hits')->insert([
            'company_id' => $s->company_id, 'site_id' => $s->id, 'day' => now()->toDateString(), 'path' => $path,
            'title' => isset($d['t']) ? Str::limit(strip_tags((string) $d['t']), 250, '') : null, 'referrer' => $ref ? Str::limit($ref, 190, '') : null,
            'visitor' => $visitor, 'new_visitor' => ! empty($d['n']), 'device' => self::device($r->userAgent()),
            'country' => ($cc = strtoupper((string) $r->headers->get('CF-IPCountry'))) && preg_match('/^[A-Z]{2}$/', $cc) && $cc !== 'XX' ? $cc : null,
            'utm_source' => isset($q['utm_source']) ? Str::limit((string) $q['utm_source'], 100, '') : null,
            'utm_campaign' => isset($q['utm_campaign']) ? Str::limit((string) $q['utm_campaign'], 150, '') : null,
            'created_at' => now(),
        ]);
        if (! $s->last_hit_at || $s->last_hit_at->lt(now()->subMinutes(5))) {
            $s->forceFill(['last_hit_at' => now()])->saveQuietly();
        }
    }

    /** Champs sensibles jamais conservés. */
    protected const SECRET = '/pass|pwd|mot_?de_?passe|card|carte|cvv|cvc|iban|rib|ssn|secret|token|captcha|nonce|_wp|csrf/i';

    /** Formulaire du site : champs reconnus (nom, e-mail, téléphone, objet, message), le reste conservé tel quel. */
    public function form(ConnectedSite $s, array $fields, ?string $form, ?string $page, string $source = 'script'): ?SiteForm
    {
        $clean = [];
        foreach (array_slice($fields, 0, 60, true) as $k => $v) {
            $k = Str::limit(trim((string) $k), 80, '');
            if ($k === '' || preg_match(self::SECRET, $k)) {
                continue;
            }
            $v = is_array($v) ? implode(', ', array_map('strval', array_slice(array_filter($v, 'is_scalar'), 0, 20))) : (string) $v;
            $v = Str::limit(trim($v), 3000, '');
            if ($v !== '') {
                $clean[$k] = $v;
            }
        }
        if (! $clean) {
            return null;
        }
        $pick = function (array $patterns) use ($clean) {
            foreach ($clean as $k => $v) {
                foreach ($patterns as $p) {
                    if (preg_match($p, $k)) {
                        return $v;
                    }
                }
            }

            return null;
        };
        $email = $pick(['/e-?mail|courriel/i']);
        if ($email && ! filter_var($email, FILTER_VALIDATE_EMAIL)) {
            $email = null;
        }
        $email ??= collect($clean)->first(fn ($v) => filter_var($v, FILTER_VALIDATE_EMAIL));
        $first = $pick(['/^(first|pr[ée]nom)/i', '/first.?name|pr[ée]nom/i']);
        $last = $pick(['/^(last|nom.?de.?famille|surname)/i', '/last.?name/i']);
        $name = $pick(['/^(your-)?name$|^nom$|full.?name|nom.?complet|^nom_?et_?pr/i']) ?? trim(($first ?? '').' '.($last ?? '')) ?: null;
        $phone = $pick(['/t[ée]l|phone|mobile|portable|whatsapp|gsm/i']);
        $subject = $pick(['/subject|objet|sujet|service|motif/i']);
        $message = $pick(['/message|comment|demande|besoin|details?|description|texte/i']);
        $f = SiteForm::create([
            'site_id' => $s->id, 'form' => $form ? Str::limit($form, 120, '') : null, 'page' => $page ? Str::limit($page, 500, '') : null,
            'name' => $name ? Str::limit($name, 160, '') : null, 'email' => $email ? Str::limit(mb_strtolower($email), 190, '') : null,
            'phone' => $phone ? Str::limit($phone, 40, '') : null, 'subject' => $subject ? Str::limit($subject, 190, '') : null, 'message' => $message,
            'data' => $clean, 'source' => $source,
        ]);
        $s->forceFill(['last_form_at' => now()])->saveQuietly();
        $c = app('tenant');
        if ($s->forms_to_crm && $c->hasModule('crm') && ($f->email || $f->phone)) {
            rescue(function () use ($f, $s) {
                $lead = new \App\Modules\Crm\Models\Lead(['title' => $s->name.' — '.($f->subject ?: $f->form ?: 'formulaire'), 'contact_name' => $f->name ?: ($f->email ?: $f->phone),
                    'email' => $f->email, 'phone' => $f->phone, 'source' => 'website',
                    'notes' => trim(($f->message ? $f->message."\n\n" : '').collect($f->data)->map(fn ($v, $k) => $k.' : '.$v)->implode("\n"))]);
                $lead->save();
                $f->forceFill(['lead_id' => (string) $lead->id])->save();
            }, null, false);
        }
        if ($s->forms_to_crm && $c->hasModule('marketing') && $f->email) {
            rescue(function () use ($f, $s) {
                $C = \App\Modules\Marketing\Models\Contact::class;
                $L = \App\Modules\Marketing\Models\MkList::class;
                $contact = $C::where('email', $f->email)->first() ?? new $C(['source' => 'website']);
                [$fn, $ln] = $f->name && str_contains($f->name, ' ') ? explode(' ', $f->name, 2) : [$f->name, null];
                $contact->first_name ??= $fn;
                $contact->last_name ??= $ln;
                $contact->email ??= $f->email;
                $contact->phone ??= $f->phone;
                $contact->last_activity_at = now();
                $contact->save();
                $list = $L::firstOrCreate(['name' => 'Formulaires — '.$s->name], ['description' => 'Personnes ayant rempli un formulaire de '.$s->domain.' (ajout automatique)']);
                $contact->lists()->syncWithoutDetaching([$list->id]);
            }, null, false);
        }
        $users = User::where('company_id', $c->id)->where('is_active', true)->get()->filter(fn ($u) => $u->hasPermission('sites_connectes.view|sites_connectes.manage'))->pluck('id');
        AppNotification::send($c->id, $users, 'site_form', 'Formulaire reçu sur '.$s->name.($f->name ? ' : '.$f->name : ''),
            Str::limit($f->message ?: collect($f->data)->implode(' · '), 140), 'sites_connectes', (string) $f->id);

        return $f;
    }

    public function stats(?ConnectedSite $s, string $from, string $to): array
    {
        $base = fn () => DB::table('sc_hits')->where('company_id', app('tenant')->id)->whereBetween('day', [$from, $to])->when($s, fn ($q) => $q->where('site_id', $s->id));
        $byDay = $base()->selectRaw('day, count(*) as views, count(distinct visitor) as visitors')->groupBy('day')->orderBy('day')->get()
            ->map(fn ($r) => ['day' => Carbon::parse($r->day)->toDateString(), 'views' => (int) $r->views, 'visitors' => (int) $r->visitors])->keyBy('day');
        $days = [];
        for ($d = Carbon::parse($from); $d->lte(Carbon::parse($to)); $d->addDay()) {
            $k = $d->toDateString();
            $days[] = $byDay[$k] ?? ['day' => $k, 'views' => 0, 'visitors' => 0];
        }
        $top = fn (string $col, int $n = 10) => $base()->whereNotNull($col)->selectRaw("$col as label, count(*) as views, count(distinct visitor) as visitors")
            ->groupBy($col)->orderByDesc('views')->limit($n)->get()->map(fn ($r) => ['label' => $r->label, 'views' => (int) $r->views, 'visitors' => (int) $r->visitors])->all();
        $titles = $base()->whereNotNull('title')->selectRaw('path, max(title) as title')->groupBy('path')->pluck('title', 'path');
        $pages = array_map(fn ($p) => $p + ['title' => $titles[$p['label']] ?? null], $top('path', 15));
        $forms = SiteForm::whereBetween('created_at', [Carbon::parse($from)->startOfDay(), Carbon::parse($to)->endOfDay()])->when($s, fn ($q) => $q->where('site_id', $s->id));

        return [
            'views' => (int) $base()->count(), 'visitors' => (int) $base()->distinct()->count('visitor'),
            'new_visitors' => (int) $base()->where('new_visitor', true)->distinct()->count('visitor'),
            'today' => (int) DB::table('sc_hits')->where('company_id', app('tenant')->id)->where('day', now()->toDateString())->when($s, fn ($q) => $q->where('site_id', $s->id))->count(),
            'forms' => (clone $forms)->count(), 'forms_new' => SiteForm::where('status', 'new')->when($s, fn ($q) => $q->where('site_id', $s->id))->count(),
            'days' => $days, 'pages' => $pages, 'referrers' => $top('referrer'), 'devices' => $top('device', 3), 'countries' => $top('country'),
            'campaigns' => $top('utm_campaign'),
        ];
    }

    /** Petit script à coller dans le site : visites + formulaires. */
    public static function script(): string
    {
        return <<<'JS'
(function(){
  var s=document.currentScript; if(!s) return;
  var k=s.getAttribute('data-key')||(s.src.match(/[?&]k=([^&]+)/)||[])[1]; if(!k) return;
  var base=s.src.replace(/\/sc\.js.*$/,'');
  var vid,isNew=0; try{vid=localStorage.getItem('_ysc');if(!vid){vid=Math.random().toString(36).slice(2)+Date.now().toString(36);localStorage.setItem('_ysc',vid);isNew=1;}}catch(e){}
  function send(path,data){var body=JSON.stringify(data);try{if(navigator.sendBeacon&&navigator.sendBeacon(base+path,new Blob([body],{type:'text/plain'})))return;}catch(e){}
    try{fetch(base+path,{method:'POST',body:body,keepalive:true,mode:'cors',headers:{'Content-Type':'text/plain'}});}catch(e){}}
  function view(){send('/api/sc/collect',{k:k,p:location.pathname,q:location.search,t:document.title,r:document.referrer,v:vid,n:isNew});isNew=0;}
  view();
  var push=history.pushState; if(push){history.pushState=function(){push.apply(this,arguments);setTimeout(view,50);};window.addEventListener('popstate',function(){setTimeout(view,50);});}
  if(s.getAttribute('data-forms')==='off') return;
  document.addEventListener('submit',function(e){
    var f=e.target; if(!f||f.tagName!=='FORM'||f.hasAttribute('data-yomara-ignore')) return;
    var out={},els=f.elements;
    for(var i=0;i<els.length;i++){var el=els[i],n=el.name||el.id; if(!n||el.disabled) continue; var t=(el.type||'').toLowerCase();
      if(t==='password'||t==='file'||t==='hidden'||t==='submit'||t==='button') continue;
      if((t==='checkbox'||t==='radio')&&!el.checked) continue;
      out[n]=out[n]?out[n]+', '+el.value:el.value;}
    send('/api/sc/form',{k:k,form:f.getAttribute('name')||f.id||f.getAttribute('action')||'',page:location.pathname,fields:out});
  },true);
})();
JS;
    }
}
