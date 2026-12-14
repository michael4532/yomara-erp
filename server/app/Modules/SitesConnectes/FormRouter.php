<?php

namespace App\Modules\SitesConnectes;

use App\Messaging\Phone;
use App\Modules\Crm\Models\Lead;
use App\Modules\Crm\Models\Stage;
use App\Modules\SitesConnectes\Models\ConnectedSite;
use App\Modules\SitesConnectes\Models\SiteForm;
use Illuminate\Support\Str;

/**
 * Formulaire reçu d'un site connecté → CRM et Marketing :
 *  - prospect : mis à jour s'il porte la même « Référence » (identifiant externe), sinon créé ; étape et commercial
 *    selon le routage choisi pour ce formulaire ;
 *  - contact Marketing : retrouvé par e-mail, sinon par téléphone (format international), puis complété ;
 *  - segments : liste et étiquette Marketing selon le formulaire (sélectionnables dans les campagnes), étiquette du salon.
 */
class FormRouter
{
    /** Segments proposés pour les formulaires du site SELAB (modifiables dans le routage). */
    public const DEFAULT_SEGMENTS = [
        'Visiteur — badge gratuit' => 'SELAB – Visiteurs',
        'Visiteur — pass professionnel' => 'SELAB – Pass pro',
        'Exposant — demande de stand' => 'SELAB – Exposants',
        'Exposant confirmé' => 'SELAB – Exposants',
        'Exposant — mise à jour de la fiche' => 'SELAB – Exposants',
        'Exposant — commande d\'options' => 'SELAB – Exposants',
        'Sponsor — demande de sponsoring' => 'SELAB – Sponsors',
        'Rendez-vous B2B — demande' => 'SELAB – B2B',
        'Demande commerciale' => 'SELAB – Contacts',
        'Contact — message' => 'SELAB – Contacts',
        'Recensement des besoins' => 'SELAB – Contacts',
    ];

    /** Champs reconnus : vont dans les champs natifs ; tous les autres restent dans la note et les champs du contact. */
    protected const NATIVE = [
        'name' => '/^(nom.?complet|full.?name|(your-)?name|nom|nom.?et.?pr[ée]nom)$/iu',
        'first' => '/^(pr[ée]nom|first.?name)$/iu',
        'last' => '/^(nom.?de.?famille|last.?name|surname)$/iu',
        'email' => '/^(e-?mail|courriel|adresse.?e-?mail)$/iu',
        'phone' => '/^(t[ée]l[ée]phone|t[ée]l|phone|mobile|whatsapp|portable)$/iu',
        'company' => '/^(entreprise|soci[ée]t[ée]|company|organisation|structure)$/iu',
        'job' => '/^(fonction|poste|job|job.?title)$/iu',
        'country' => '/^(pays|country)$/iu',
        'ref' => '/^(r[ée]f[ée]rence|external.?ref|ref)$/iu',
        'salon' => '/^(salon|[ée]v[ée]nement|event)$/iu',
        'amount' => '/^(montant.?estim[ée]|montant|budget)$/iu',
    ];

    /** Routage enregistré pour ce formulaire (étape, commercial, segment). */
    public static function route(ConnectedSite $s, ?string $form): array
    {
        $all = (array) ($s->routing ?? []);
        $r = $form !== null ? (array) ($all[$form] ?? []) : [];

        return [
            'stage_id' => $r['stage_id'] ?? null,
            'owner_id' => isset($r['owner_id']) ? (int) $r['owner_id'] : null,
            'segment' => array_key_exists('segment', $r) ? ($r['segment'] ?: null) : (self::DEFAULT_SEGMENTS[(string) $form] ?? null),
        ];
    }

    protected static function pick(array $data, string $what): ?string
    {
        foreach ($data as $k => $v) {
            if (preg_match(self::NATIVE[$what], trim((string) $k))) {
                $v = trim((string) $v);

                return $v === '' ? null : $v;
            }
        }

        return null;
    }

    /** @return array{lead_id: ?string, contact_id: ?int, updated: bool, error: ?string} */
    public function handle(ConnectedSite $s, SiteForm $f): array
    {
        $c = app('tenant');
        $data = (array) $f->data;
        $route = self::route($s, $f->form);
        $ref = ($r = self::pick($data, 'ref')) ? Str::limit($r, 64, '') : null;
        $first = self::pick($data, 'first');
        $last = self::pick($data, 'last');
        $name = self::pick($data, 'name') ?? (trim(($first ?? '').' '.($last ?? '')) ?: null) ?? $f->name;
        $email = $f->email;
        $phone = self::pick($data, 'phone') ?? $f->phone;
        $company = self::pick($data, 'company');
        $job = self::pick($data, 'job');
        $country = self::pick($data, 'country');
        $salon = self::pick($data, 'salon');
        $amount = ($a = self::pick($data, 'amount')) && preg_match('/\d/', $a) ? (float) preg_replace('/[^\d.]/', '', str_replace(',', '.', preg_replace('/\s/u', '', $a))) : null;
        $tags = array_values(array_filter([$route['segment'], $salon]));
        $out = ['lead_id' => null, 'contact_id' => null, 'updated' => false, 'error' => null];
        $errors = [];

        if ($s->forms_to_crm && $c->hasModule('crm') && ($email || $phone || $ref)) {
            try {
                [$lead, $updated] = $this->lead($s, $f, $route, compact('ref', 'name', 'email', 'phone', 'company', 'job', 'country', 'amount', 'tags', 'data'));
                $out['lead_id'] = (string) $lead->id;
                $out['updated'] = $updated;
            } catch (\Throwable $e) {
                $errors[] = 'Prospect : '.$e->getMessage();
            }
        }
        if ($s->forms_to_crm && $c->hasModule('marketing') && ($email || $phone)) {
            try {
                $contact = $this->contact($s, compact('first', 'last', 'name', 'email', 'phone', 'company', 'job', 'country', 'tags', 'data') + ['lead_id' => $out['lead_id'], 'segment' => $route['segment']]);
                $out['contact_id'] = $contact->id;
            } catch (\Throwable $e) {
                $errors[] = 'Contact : '.$e->getMessage();
            }
        }
        $f->forceFill(['lead_id' => $out['lead_id'], 'contact_id' => $out['contact_id'] ? (string) $out['contact_id'] : null, 'external_ref' => $ref])->save();
        $out['error'] = $errors ? Str::limit(implode(' · ', $errors), 480, '') : null;

        return $out;
    }

    /** Note lisible : tous les champs reçus, dans l'ordre. */
    protected static function note(SiteForm $f, array $data): string
    {
        $lines = ['['.now()->format('d/m/Y H:i').'] '.($f->form ?: 'Formulaire').($f->page ? ' — '.$f->page : '')];
        foreach ($data as $k => $v) {
            $lines[] = $k.' : '.$v;
        }

        return implode("\n", $lines);
    }

    protected function lead(ConnectedSite $s, SiteForm $f, array $route, array $x): array
    {
        $lead = $x['ref'] ? Lead::where('external_ref', $x['ref'])->orderBy('created_at')->first() : null;
        $updated = (bool) $lead;
        $note = self::note($f, $x['data']);
        $stage = $route['stage_id'] ? Stage::where('id', $route['stage_id'])->first() : null;
        if (! $lead) {
            $lead = new Lead([
                'title' => Str::limit(($x['company'] ?: $x['name'] ?: $x['email'] ?: $x['phone'] ?: 'Prospect').' — '.($f->form ?: $s->name), 250, ''),
                'source' => 'website',
            ]);
            $lead->external_ref = $x['ref'];
            $lead->stage_id = $stage?->id ?? Stage::where('kind', 'open')->where('name', 'Nouveau')->value('id');
            $lead->notes = $note;
        } else {
            // Mise à jour de la même affaire : nouvelle note en tête, l'historique est gardé
            $lead->notes = Str::limit($note."\n\n".(string) $lead->notes, 9800, '…');
            // Étape : seulement vers l'avant, jamais sur une affaire close
            $current = $lead->stage;
            if ($stage && $lead->status === 'open' && (! $current || $stage->sequence > $current->sequence || $stage->kind !== 'open')) {
                $lead->stage_id = $stage->id;
            }
        }
        if ($route['owner_id'] && (! $lead->exists || ! $lead->owner_id)) {
            $lead->owner_id = $route['owner_id'];
        }
        foreach (['contact_name' => $x['name'], 'email' => $x['email'], 'phone' => $x['phone'], 'company_name' => $x['company']] as $k => $v) {
            if ($v) {
                $lead->{$k} = Str::limit($v, $k === 'phone' ? 50 : 250, '');
            }
        }
        if ($x['amount'] && $x['amount'] > 0) {
            $lead->expected_revenue = $x['amount'];
        }
        $tags = array_unique(array_filter(array_merge(array_map('trim', explode(',', (string) $lead->tags)), $x['tags'])));
        $lead->tags = Str::limit(implode(', ', $tags), 250, '');
        $lead->save();

        return [$lead, $updated];
    }

    protected function contact(ConnectedSite $s, array $x): \App\Modules\Marketing\Models\Contact
    {
        $C = \App\Modules\Marketing\Models\Contact::class;
        $L = \App\Modules\Marketing\Models\MkList::class;
        $email = $x['email'] ? mb_strtolower($x['email']) : null;
        $e164 = Phone::e164($x['phone']);
        $contact = $email ? $C::where('email', $email)->first() : null;
        if (! $contact && $e164) {
            $tail = substr($e164, -8);
            $contact = $C::where('phone', 'like', '%'.substr($tail, -4).'%')->get()->first(fn ($k) => Phone::e164($k->phone) === $e164);
        }
        $contact ??= new $C(['source' => 'website']);
        [$fn, $ln] = $x['first'] || $x['last'] ? [$x['first'], $x['last']] : ($x['name'] && str_contains($x['name'], ' ') ? explode(' ', $x['name'], 2) : [$x['name'], null]);
        // Les nouvelles informations remplacent les anciennes (la personne a mis à jour sa fiche)
        foreach (['first_name' => $fn, 'last_name' => $ln, 'company_name' => $x['company']] as $k => $v) {
            if ($v) {
                $contact->{$k} = Str::limit($v, 160, '');
            }
        }
        $contact->email ??= $email;
        if ($e164) {
            $contact->phone = $e164;
        }
        $fields = (array) ($contact->fields ?? []);
        foreach ($x['data'] as $k => $v) {
            $key = trim((string) $k);
            if ($key === '' || preg_match('/^(nom.?complet|pr[ée]nom|nom.?de.?famille|e-?mail|t[ée]l[ée]phone|entreprise|message|objet)$/iu', $key)) {
                continue;
            }
            $fields[$key] = Str::limit((string) $v, 500, '');
        }
        $contact->fields = $fields ?: null;
        $tags = array_unique(array_filter(array_merge(array_map('trim', explode(',', (string) $contact->tags)), $x['tags'])));
        $contact->tags = Str::limit(implode(', ', $tags), 250, '');
        if ($x['lead_id']) {
            $contact->lead_id = $x['lead_id'];
        }
        $contact->last_activity_at = now();
        $contact->save();
        $lists = [$L::firstOrCreate(['name' => 'Formulaires — '.$s->name], ['description' => 'Personnes ayant rempli un formulaire de '.$s->domain.' (ajout automatique)'])->id];
        if ($x['segment']) {
            $lists[] = $L::firstOrCreate(['name' => $x['segment']], ['description' => 'Segment alimenté par les formulaires de '.$s->name])->id;
        }
        $contact->lists()->syncWithoutDetaching($lists);

        return $contact;
    }
}
