<?php

namespace App\Modules\Marketing;

use App\Http\Controllers\Controller;
use App\Messaging\MessagingService;
use App\Messaging\Phone;
use App\Models\ActivityLog;
use App\Models\User;
use App\Modules\Core\Models\Partner;
use App\Modules\Marketing\Models\Campaign;
use App\Modules\Marketing\Models\CampaignMessage;
use App\Modules\Marketing\Models\Contact;
use App\Modules\Marketing\Models\MkList;
use App\Modules\Marketing\Models\Template;
use App\Modules\Marketing\Models\Segment;
use App\Modules\Marketing\Models\Form;
use App\Modules\Marketing\Models\Automation;
use App\Modules\Marketing\Models\Click;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\File;
use Illuminate\Support\Str;
use Illuminate\Validation\Rule;

class MarketingController extends Controller
{
    public function __construct(protected CampaignService $campaigns, protected MessagingService $messaging) {}

    protected function fail(string $m)
    {
        return response()->json(['message' => $m], 422);
    }

    public function overview()
    {
        $company = app('tenant');

        return [
            'lists' => MkList::withCount('contacts')->orderBy('name')->get(),
            'segments' => Segment::orderBy('name')->get(),
            'forms_count' => Form::count(),
            'automations_active' => Automation::where('status', 'active')->count(),
            'templates' => ($tc = Campaign::whereNotNull('template_id')->whereIn('status', ['draft', 'scheduled'])->selectRaw('template_id, count(*) n')->groupBy('template_id')->pluck('n', 'template_id'))
                ? Template::latest('updated_at')->latest('id')->get()->map(fn ($t) => $t->toArray() + ['campaigns_count' => (int) ($tc[$t->id] ?? 0)]) : [],
            'template_categories' => Template::whereNotNull('category')->distinct()->orderBy('category')->pluck('category'),
            // Contenu inclus pour l'affichage en grille (vignette du modèle utilisé) ; HTML très lourd omis
            // (audit : aperçu limité aux 60 plus récentes et HTML ≤ 80 Ko, pour garder la page légère sur téléphone)
            'campaigns' => Campaign::latest('id')->limit(200)->get()->values()->map(fn ($c, $i) => $c->only(['id', 'name', 'kind', 'channel', 'subject', 'status', 'scheduled_at', 'sent_at', 'stats', 'list_ids', 'created_at', 'text', 'template_id'])
                + ($i < 60 ? ['blocks' => $c->blocks, 'style' => $c->style, 'html' => strlen((string) $c->html) <= 80000 ? $c->html : null] : [])
                + ['status_label' => Campaign::STATUSES[$c->status] ?? $c->status, 'kind_label' => Campaign::KINDS[$c->kind] ?? $c->kind]),
            'contacts_total' => Contact::count(),
            // Contacts joignables par canal (adresse présente, non désinscrits, canal autorisé)
            'reach' => ['email' => Contact::reachable(Contact::query(), 'email')->count(), 'sms' => Contact::reachable(Contact::query(), 'sms')->count(),
                'whatsapp' => Contact::reachable(Contact::query(), 'whatsapp')->count()],
            // Corbeille : campagnes et modèles supprimés, gardés 30 jours
            'trash' => [
                'campaigns' => Campaign::onlyTrashed()->latest('deleted_at')->limit(200)->get()->map(fn ($c) => $c->only(['id', 'name', 'kind', 'channel', 'status', 'sent_at', 'stats', 'created_at', 'deleted_at'])
                    + ['status_label' => Campaign::STATUSES[$c->status] ?? $c->status, 'kind_label' => Campaign::KINDS[$c->kind] ?? $c->kind, 'purge_at' => $c->deleted_at?->copy()->addDays(Campaign::TRASH_DAYS)->toDateString()]),
                'templates' => Template::onlyTrashed()->latest('deleted_at')->limit(200)->get(['id', 'name', 'channel', 'subject', 'deleted_at'])
                    ->map(fn ($t) => $t->toArray() + ['purge_at' => $t->deleted_at?->copy()->addDays(Template::TRASH_DAYS)->toDateString()]),
                'days' => Campaign::TRASH_DAYS,
            ],
            'projects' => \Illuminate\Support\Facades\Schema::hasTable('ct_projects')
                ? \Illuminate\Support\Facades\DB::table('ct_projects')->where('company_id', $company->id)->whereNull('deleted_at')->where('active', true)->orderBy('name')->get(['id', 'name', 'color'])
                : [],
            'channels' => $this->messaging->available($company),
            'kinds' => Campaign::KINDS,
            'block_types' => EmailRenderer::BLOCK_TYPES,
            'variables' => ['prenom', 'nom', 'nom_complet', 'societe', 'email', 'telephone', 'ville', 'entreprise', 'lien_desinscription'],
            'has_crm' => $company->hasModule('crm'),
        ];
    }

    // ---------- Listes et contacts ----------

    public function storeList(Request $r)
    {
        $d = $r->validate(['name' => 'required|string|max:120', 'description' => 'nullable|string|max:255', 'channel' => 'nullable|in:email,sms,whatsapp', 'contact_ids' => 'nullable|array|max:20000', 'contact_ids.*' => 'integer']);
        $l = MkList::create(collect($d)->except('contact_ids')->all());
        // Liste faite d'une sélection de contacts (ex. pour lancer une campagne à ces personnes)
        if (! empty($d['contact_ids'])) {
            $l->contacts()->syncWithoutDetaching(Contact::whereIn('id', $d['contact_ids'])->pluck('id')->all());
        }

        return response()->json($l->loadCount('contacts'), 201);
    }

    public function updateList(Request $r, int $id)
    {
        $l = MkList::findOrFail($id);
        $d = $r->validate(['name' => 'sometimes|string|max:120', 'description' => 'nullable|string|max:255', 'channel' => 'nullable|in:email,sms,whatsapp', 'contact_ids' => 'nullable|array|max:20000', 'contact_ids.*' => 'integer']);
        $l->update(collect($d)->except('contact_ids')->all());
        // Contacts existants choisis par recherche : ajoutés à la liste (les autres membres restent)
        if (! empty($d['contact_ids'])) {
            $l->contacts()->syncWithoutDetaching(Contact::whereIn('id', $d['contact_ids'])->pluck('id')->all());
        }

        return $l;
    }

    public function destroyList(int $id)
    {
        $l = MkList::findOrFail($id);
        $l->contacts()->detach();
        $l->delete();

        return ['ok' => true];
    }

    public function contacts(Request $r)
    {
        $q = Contact::query()->with('lists:id,name')->orderBy('last_name')->orderBy('first_name');
        if ($l = $r->query('list_id')) {
            $q->whereHas('lists', fn ($w) => $w->where('mk_lists.id', $l));
        }
        if ($s = $r->query('q')) {
            $q->where(fn ($w) => $w->where('first_name', 'like', "%$s%")->orWhere('last_name', 'like', "%$s%")->orWhere('email', 'like', "%$s%")->orWhere('phone', 'like', "%$s%")->orWhere('company_name', 'like', "%$s%"));
        }

        if ($sid = $r->query('segment_id')) {
            $seg = Segment::findOrFail($sid);
            Segment::apply($q, $seg->match, (array) $seg->conditions);
        }
        if ($r->query('sort') === 'score') {
            $q->reorder('score', 'desc');
        }

        return ['data' => $q->limit(1000)->get(), 'total' => (clone $q)->count()];
    }

    protected function contactRules(): array
    {
        return [
            'first_name' => 'nullable|string|max:120', 'last_name' => 'nullable|string|max:120', 'company_name' => 'nullable|string|max:190',
            'email' => 'nullable|email|max:190', 'phone' => 'nullable|string|max:40', 'tags' => 'nullable|string|max:190',
            'list_ids' => 'nullable|array', 'list_ids.*' => ['integer', Rule::exists('mk_lists', 'id')->where('company_id', app('tenant')->id)],
            'unsubscribed_email' => 'nullable|boolean', 'unsubscribed_sms' => 'nullable|boolean', 'unsubscribed_whatsapp' => 'nullable|boolean',
            'birthday' => 'nullable|date', 'channels' => ['nullable', 'string', 'max:40', 'regex:/^(email|sms|whatsapp)(,(email|sms|whatsapp))*$/'], 'city' => 'nullable|string|max:120', 'fields' => 'nullable|array', 'fields.*' => 'nullable|string|max:500',
        ];
    }

    protected function fillContact(Contact $c, array $d): Contact
    {
        $oldTags = $c->exists ? $c->tagList() : [];
        $oldLists = $c->exists ? $c->lists()->pluck('mk_lists.id')->all() : [];
        $c->fill(collect($d)->only(['first_name', 'last_name', 'company_name', 'email', 'phone', 'tags', 'birthday', 'city', 'fields', 'channels'])->all());
        foreach (['email', 'sms', 'whatsapp'] as $ch) {
            if (array_key_exists('unsubscribed_'.$ch, $d)) {
                $c->{'unsubscribed_'.$ch.'_at'} = $d['unsubscribed_'.$ch] ? ($c->{'unsubscribed_'.$ch.'_at'} ?? now()) : null;
            }
        }
        $c->save();
        if (array_key_exists('list_ids', $d)) {
            $c->lists()->sync($d['list_ids'] ?? []);
        }
        $engine = app(AutomationEngine::class);
        if ($new = array_values(array_diff(array_map('intval', $d['list_ids'] ?? []), $oldLists))) {
            $engine->listJoined($c, $new);
        }
        if ($added = array_values(array_diff($c->tagList(), $oldTags))) {
            $engine->tagsAdded($c, $added);
        }

        return $c->fresh('lists');
    }

    public function storeContact(Request $r)
    {
        $d = $r->validate($this->contactRules());
        if (empty($d['email']) && empty($d['phone'])) {
            return $this->fail('Indiquez au moins un e-mail ou un téléphone.');
        }
        if ($dup = $this->find($d['email'] ?? null, $d['phone'] ?? null)) {
            $before = $dup->lists()->pluck('mk_lists.id')->all();
            $dup->lists()->syncWithoutDetaching($d['list_ids'] ?? []);
            if ($new = array_values(array_diff(array_map('intval', $d['list_ids'] ?? []), $before))) {
                app(AutomationEngine::class)->listJoined($dup, $new);
            }

            return response()->json($dup->fresh('lists'), 200);
        }

        return response()->json($this->fillContact(new Contact(['source' => 'manual']), $d), 201);
    }

    public function updateContact(Request $r, int $id)
    {
        return $this->fillContact(Contact::findOrFail($id), $r->validate($this->contactRules()));
    }

    public function destroyContact(int $id)
    {
        $c = Contact::findOrFail($id);
        $c->lists()->detach();
        $c->delete();

        return ['ok' => true];
    }

    protected function find(?string $email, ?string $phone): ?Contact
    {
        if ($email) {
            $e = mb_strtolower(trim($email));
            if ($this->emailIndex !== null) {
                if (isset($this->emailIndex[$e])) {
                    return $this->emailIndex[$e];
                }
            } elseif ($c = Contact::where('email', $e)->first()) {
                return $c;
            }
        }
        if ($phone && ($digits = Phone::digits($phone))) {
            if ($this->phoneIndex !== null) {
                return $this->phoneIndex[$digits] ?? null;
            }

            return Contact::whereNotNull('phone')->get()->first(fn ($c) => Phone::digits($c->phone) === $digits);
        }

        return null;
    }

    /** Import en nombre : index téléphone → contact, construit une fois (au lieu de relire tous les contacts par ligne). */
    protected ?array $phoneIndex = null;

    /** Import en nombre : index e-mail → contact. */
    protected ?array $emailIndex = null;

    /** Colonnes d'un fichier Excel / CSV reconnues d'après leur en-tête. */
    public const FILE_FIELDS = ['first_name', 'last_name', 'company_name', 'email', 'phone', 'city', 'tags'];

    protected function guessMapping(array $headers): array
    {
        $rules = [
            'email' => '/e-?mail|courriel|mail/iu',
            'first_name' => '/pr[ée]nom|first ?name|given/iu',
            'company_name' => '/soci[ée]t[ée]|entreprise|company|organi[sz]ation|raison sociale|structure|employeur/iu',
            'phone' => '/t[ée]l|phone|mobile|portable|sms|whatsapp|gsm|num[ée]ro|contact/iu',
            'city' => '/ville|city|commune|localit/iu',
            'tags' => '/tags?$|[ée]tiquette/iu',
            'last_name' => '/^\s*nom\b|last ?name|surname|nom de famille|^name$|nom complet|full ?name/iu',
        ];
        $map = array_fill_keys(self::FILE_FIELDS, null);
        $used = [];
        foreach ($rules as $field => $re) {
            foreach ($headers as $i => $h) {
                if (! isset($used[$i]) && $h !== '' && preg_match($re, (string) $h)) {
                    $map[$field] = $i;
                    $used[$i] = true;
                    break;
                }
            }
        }

        return $map;
    }

    /** Fichier envoyé → [en-têtes, lignes], lu avec l'extension d'origine. */
    protected function readUpload(Request $r): array
    {
        $r->validate(['file' => 'required|file|max:20480']);
        $f = $r->file('file');
        $ext = strtolower($f->getClientOriginalExtension());
        abort_unless(in_array($ext, ['xlsx', 'csv', 'txt'], true), 422, 'Format non pris en charge : enregistrez le fichier en .xlsx (Excel) ou .csv. Les anciens fichiers .xls doivent être réenregistrés depuis Excel.');
        abort_if($ext === 'xlsx' && ! class_exists(\ZipArchive::class), 422, 'Lecture Excel indisponible sur ce serveur : enregistrez le fichier en .csv.');
        $tmp = tempnam(sys_get_temp_dir(), 'mki').'.'.$ext;
        copy($f->getRealPath(), $tmp);
        try {
            return \App\Modules\ImportExport\Sheet::read($tmp, 50000);
        } catch (\Throwable $e) {
            abort(422, 'Fichier illisible : vérifiez qu\'il s\'agit bien d\'un classeur Excel (.xlsx) ou d\'un CSV.');
        } finally {
            @unlink($tmp);
            @unlink($tmp.'.utf8.csv');
        }
    }

    /** Aperçu d'un fichier à importer : colonnes, premières lignes et correspondance proposée. */
    public function importPreview(Request $r)
    {
        [$headers, $rows] = $this->readUpload($r);
        abort_if(! $headers, 422, 'Le fichier est vide.');

        return ['headers' => $headers, 'sample' => array_slice($rows, 0, 5), 'total' => count($rows), 'mapping' => $this->guessMapping($headers)];
    }

    /** Import : clients (contacts de l'ERP), prospects du CRM ou texte collé depuis Excel. */
    public function import(Request $r)
    {
        $d = $r->validate([
            'list_id' => ['required', 'integer', Rule::exists('mk_lists', 'id')->where('company_id', app('tenant')->id)],
            'source' => 'required|in:partners,leads,text,file',
            'mapping' => 'required_if:source,file|nullable|string|max:2000',
            'text' => 'required_if:source,text|nullable|string|max:500000',
            'partner_type' => 'nullable|in:prospect,customer,supplier,both,all',
            'project_id' => ['nullable', 'uuid', \App\Support\TenantRef::of('ct_projects')],
            'salesperson_id' => 'nullable|integer',
            'only_channel' => 'nullable|in:email,sms,whatsapp',
        ]);
        $only = $d['only_channel'] ?? null;
        $list = MkList::findOrFail($d['list_id']);
        $rows = [];
        // Accès au mailing donné seulement par une équipe de projet : uniquement les contacts de ces projets
        $u = $r->user();
        $mailingProjects = \App\Support\ProjectAccess::projectsWith($u, 'mailing');
        $byRole = $u->is_super_admin || (fn () => $this->roleForChecks()?->allows('marketing.manage') || in_array('marketing.manage', (array) $this->permission_grants, true))->call($u);
        if (! $byRole) {
            abort_unless($d['source'] === 'partners' && ! empty($d['project_id']) && in_array($d['project_id'], $mailingProjects, true), 403,
                'Votre accès au mailing vaut pour les contacts de vos projets : choisissez l\'un d\'eux.');
        }
        if ($d['source'] === 'partners') {
            $q = Partner::query()->where('active', true);
            // Seulement les contacts que la personne a le droit de voir, et au besoin d'un projet ou d'un commercial
            \App\Support\ContactScope::apply($q, $r->user());
            if (! empty($d['project_id'])) {
                $q->whereJsonContains('project_ids', $d['project_id']);
            }
            if (! empty($d['salesperson_id'])) {
                $q->where('salesperson_id', $d['salesperson_id']);
            }
            if (($d['partner_type'] ?? 'customer') !== 'all') {
                $t = $d['partner_type'] ?? 'customer';
                $q->whereIn('type', $t === 'prospect' ? ['prospect'] : [$t, 'both']);
            }
            foreach ($q->get() as $p) {
                $rows[] = ['company_name' => $p->is_company ? $p->name : null, 'last_name' => $p->is_company ? null : $p->name, 'email' => $p->email, 'phone' => $p->phone, 'source' => 'partner', 'partner_id' => $p->id];
            }
        } elseif ($d['source'] === 'leads') {
            abort_unless(app('tenant')->hasModule('crm'), 422, 'Le module CRM n\'est pas activé.');
            foreach (\App\Modules\Crm\Models\Lead::where('status', 'open')->get() as $l) {
                $rows[] = ['last_name' => $l->contact_name, 'company_name' => $l->company_name, 'email' => $l->email, 'phone' => $l->phone, 'source' => 'lead', 'lead_id' => $l->id];
            }
        } elseif ($d['source'] === 'file') {
            [$headers, $lines] = $this->readUpload($r);
            $map = array_intersect_key((array) json_decode((string) $d['mapping'], true), array_flip(self::FILE_FIELDS));
            abort_unless(isset($map['email']) || isset($map['phone']), 422, 'Indiquez au moins la colonne de l\'e-mail ou du téléphone.');
            foreach ($lines as $cells) {
                $row = ['source' => 'import'];
                foreach ($map as $field => $col) {
                    if ($col === null || $col === '' || ! array_key_exists((int) $col, $cells)) {
                        continue;
                    }
                    $v = trim((string) $cells[(int) $col]);
                    if ($v === '') {
                        continue;
                    }
                    $row[$field] = mb_substr($v, 0, $field === 'company_name' ? 190 : ($field === 'phone' ? 40 : 120));
                }
                if (isset($row['email']) && ! filter_var($row['email'], FILTER_VALIDATE_EMAIL)) {
                    unset($row['email']);
                }
                if (isset($row['email'])) {
                    $row['email'] = mb_strtolower($row['email']);
                }
                $rows[] = $row;
            }
        } else {
            foreach (preg_split('/\R/', (string) $d['text']) as $i => $line) {
                $cells = array_map('trim', str_getcsv($line, str_contains($line, ';') ? ';' : (str_contains($line, "\t") ? "\t" : ',')));
                if (count(array_filter($cells)) === 0 || ($i === 0 && preg_match('/e-?mail|nom|t[ée]l/i', $line) && ! preg_match('/@/', $line))) {
                    continue;
                }
                $email = collect($cells)->first(fn ($c) => filter_var($c, FILTER_VALIDATE_EMAIL));
                $phone = collect($cells)->first(fn ($c) => ! filter_var($c, FILTER_VALIDATE_EMAIL) && preg_match('/^\+?[\d\s.\-()]{8,}$/', $c));
                $names = array_values(array_filter($cells, fn ($c) => $c !== $email && $c !== $phone && $c !== ''));
                $rows[] = ['first_name' => $names[0] ?? null, 'last_name' => $names[1] ?? null, 'company_name' => $names[2] ?? null, 'email' => $email, 'phone' => $phone, 'source' => 'import'];
            }
        }
        $added = $updated = $skipped = 0;
        // Gros fichier (2 000 contacts…) : index e-mail et téléphone construits une fois, appartenance à la liste en un lot,
        // au lieu de 4 à 5 requêtes par ligne (l'import dépassait le temps permis par l'hébergeur et rien n'était ajouté)
        if (count($rows) > 50) {
            $this->phoneIndex = [];
            foreach (Contact::whereNotNull('phone')->get() as $c) {
                if ($dg = Phone::digits($c->phone)) {
                    $this->phoneIndex[$dg] ??= $c;
                }
            }
            $this->emailIndex = [];
            foreach (array_chunk(array_values(array_unique(array_map(fn ($e) => mb_strtolower(trim((string) $e)), array_filter(array_column($rows, 'email'))))), 800) as $chunk) {
                foreach (Contact::whereIn('email', $chunk)->get() as $c) {
                    $this->emailIndex[mb_strtolower($c->email)] ??= $c;
                }
            }
        }
        @set_time_limit(600);
        $members = array_flip(DB::table('mk_list_contact')->where('list_id', $list->id)->pluck('contact_id')->map(fn ($x) => (int) $x)->all());
        $joined = [];
        foreach ($rows as $row) {
            // Import « SMS / WhatsApp uniquement » : l'e-mail n'est pas repris ; « e-mail uniquement » : le téléphone non plus
            if ($only) {
                if ($only === 'email') {
                    unset($row['phone']);
                } else {
                    unset($row['email']);
                }
                $row['channels'] = $only;
            }
            if (empty($row['email']) && empty($row['phone'])) {
                $skipped++;

                continue;
            }
            if ($c = $this->find($row['email'] ?? null, $row['phone'] ?? null)) {
                $updated++;
                if ($only && $c->channels && ! in_array($only, explode(',', $c->channels), true)) {
                    $c->forceFill(['channels' => $c->channels.','.$only])->saveQuietly(); // déjà limité à un autre canal : on ajoute celui-ci
                }
            } else {
                $c = Contact::create($row);
                $added++;
                if ($this->phoneIndex !== null && ! empty($row['phone']) && ($dg = Phone::digits($row['phone']))) {
                    $this->phoneIndex[$dg] ??= $c;
                }
                if ($this->emailIndex !== null && ! empty($row['email'])) {
                    $this->emailIndex[mb_strtolower($row['email'])] ??= $c;
                }
            }
            if (! isset($members[$c->id])) {
                $members[$c->id] = true;
                $joined[$c->id] = $c;
            }
        }
        foreach (array_chunk(array_keys($joined), 500) as $ids) {
            DB::table('mk_list_contact')->insertOrIgnore(array_map(fn ($id) => ['list_id' => $list->id, 'contact_id' => $id], $ids));
        }
        if ($joined && $r->boolean('trigger_automations', true)) {
            $engine = app(AutomationEngine::class);
            foreach ($joined as $c) {
                $engine->listJoined($c, [$list->id]);
            }
        }
        ActivityLog::record('marketing.import', $list, compact('added', 'updated', 'skipped'));

        return ['added' => $added, 'updated' => $updated, 'skipped' => $skipped, 'list_total' => $list->contacts()->count()];
    }

    // ---------- Modèles ----------

    protected function contentRules(): array
    {
        return [
            'name' => 'sometimes|required|string|max:190', 'channel' => 'sometimes|in:email,sms,whatsapp', 'subject' => 'nullable|string|max:190', 'preheader' => 'nullable|string|max:190',
            'blocks' => 'nullable|array|max:80', 'blocks.*.type' => ['required', Rule::in(EmailRenderer::BLOCK_TYPES)],
            'html' => 'nullable|string|max:300000', 'text' => 'nullable|string|max:2000', 'style' => 'nullable|array',
        ];
    }

    /** validate() ne garde que les clés décrites : les blocs et le style sont repris tels quels. */
    protected function content(Request $r, array $rules): array
    {
        $d = $r->validate($rules);
        foreach (['blocks', 'style'] as $k) {
            if ($r->has($k)) {
                $d[$k] = $r->input($k);
            }
        }

        return $d;
    }

    public function template(Request $r, int $id)
    {
        $t = Template::findOrFail($id);
        $this->canEditTemplate($r, $t, view: true);

        return $t->setAttribute('can_manage', $r->user()->hasPermission('marketing.manage'));
    }

    /** Gestionnaire du marketing, ou collègue ajouté au modèle (lecture : aussi les lecteurs du marketing). */
    private function canEditTemplate(Request $r, Template $t, bool $view = false): void
    {
        $u = $r->user();
        abort_unless($u->hasPermission($view ? 'marketing.view|marketing.manage' : 'marketing.manage') || $t->isCollaborator($u), 403,
            'Ce modèle ne vous a pas été partagé.');
    }

    /** Collègues ajoutés au modèle et collègues que l'on peut ajouter. */
    public function templateCollaborators(Request $r, int $id)
    {
        $t = Template::findOrFail($id);
        $ids = array_map('intval', $t->collaborators ?? []);
        $card = fn ($u) => ['id' => $u->id, 'name' => $u->name, 'email' => $u->email];
        $users = User::where('company_id', $t->company_id)->where('is_active', true)->where('id', '!=', $r->user()->id)->orderBy('name')->get(['id', 'name', 'email']);

        return ['data' => [
            'members' => $users->filter(fn ($u) => in_array($u->id, $ids, true))->map($card)->values(),
            'colleagues' => $users->reject(fn ($u) => in_array($u->id, $ids, true))->map($card)->values(),
        ]];
    }

    /** Liste complète des collègues du modèle ; les nouveaux sont prévenus tout de suite (ouvre le modèle). */
    public function updateTemplateCollaborators(Request $r, int $id)
    {
        $t = Template::findOrFail($id);
        $v = $r->validate(['user_ids' => 'present|array|max:50', 'user_ids.*' => 'integer', 'message' => 'nullable|string|max:500']);
        $ids = User::where('company_id', $t->company_id)->where('is_active', true)->whereIn('id', $v['user_ids'])->pluck('id')->map(fn ($x) => (int) $x)->values()->all();
        $before = array_map('intval', $t->collaborators ?? []);
        $t->collaborators = $ids ?: null;
        $t->save();
        $added = array_values(array_diff($ids, $before));
        if ($added) {
            $kind = ['email' => 'e-mail', 'sms' => 'SMS', 'whatsapp' => 'WhatsApp'][$t->channel] ?? $t->channel;
            \App\Models\AppNotification::send($t->company_id, $added, 'marketing', $r->user()->name.' vous a ajouté au modèle '.$kind.' « '.$t->name.' »',
                trim('Vous pouvez le modifier. '.($v['message'] ?? '')), 'marketing', 'template:'.$t->id, $r->user()->id);
        }

        return $this->templateCollaborators($r, $id);
    }

    /** Copie d'un modèle (« … (copie) »), dans la même catégorie. */
    public function duplicateTemplate(Request $r, int $id)
    {
        $t = Template::findOrFail($id);
        $copy = $t->replicate(['collaborators', 'premium_key', 'deleted_at']);
        $copy->name = mb_substr($t->name.' (copie)', 0, 190);
        $copy->save();

        return response()->json($copy, 201);
    }

    /** Catalogue des modèles premium : aperçu gratuit, prix, déjà achetés. */
    public function premium(Request $r)
    {
        $cid = app('tenant')->id;
        $owned = \App\Models\ModuleOrder::where('company_id', $cid)->where('module_key', 'like', 'mktpl:%')->where('status', 'paid')->pluck('module_key')->map(fn ($k) => substr($k, 6))->all();
        $installed = Template::where('company_id', $cid)->whereNotNull('premium_key')->pluck('id', 'premium_key');

        return ['price' => PremiumTemplates::price(), 'currency' => 'XOF', 'data' => collect(PremiumTemplates::all())->map(fn ($p) => [
            'key' => $p['key'], 'channel' => $p['channel'], 'name' => $p['name'], 'category' => $p['category'], 'description' => $p['description'],
            'subject' => $p['subject'] ?? null, 'text' => $p['text'] ?? null, 'style' => $p['style'] ?? null,
            'owned' => in_array($p['key'], $owned, true), 'template_id' => $installed[$p['key']] ?? null,
        ])->values()];
    }

    /** Aperçu exact d'un modèle premium (e-mail), marqué « Aperçu » : le contenu ne devient modifiable qu'après achat. */
    public function premiumPreview(string $key)
    {
        $p = PremiumTemplates::find($key);
        abort_unless($p, 404);
        if ($p['channel'] !== 'email') {
            return ['html' => null, 'text' => $p['text']];
        }
        $html = (new EmailRenderer(app('tenant')))->render($p['blocks'], null, $p['style'] ?? null,
            ['prenom' => 'Awa', 'nom' => 'Koné', 'nom_complet' => 'Awa Koné', 'societe' => 'Société exemple', 'email' => 'awa@exemple.ci', 'telephone' => '+225 07 00 00 00 00', 'subject' => $p['subject'] ?? ''], $p['preheader'] ?? null);
        $mark = '<div style="position:sticky;top:0;z-index:9;background:#0B1B3A;color:#fff;text-align:center;font:bold 12px Arial;letter-spacing:2px;padding:6px;">APERÇU · MODÈLE PREMIUM</div>';
        $html = preg_replace('/<body([^>]*)>/i', '<body$1>'.$mark, $html, 1);

        return ['html' => $html];
    }

    /** Modèle déjà payé : (ré)installé dans les modèles de la société. */
    public function premiumInstall(Request $r, string $key)
    {
        abort_unless(\App\Store\ModuleStore::ownsTemplate(app('tenant')->id, $key), 402, 'Achetez d\'abord ce modèle.');
        $t = PremiumTemplates::install(app('tenant')->id, $key);
        abort_unless($t, 404);

        return $t;
    }

    /** Modèles que des collègues m'ont partagés. */
    public function sharedTemplates(Request $r)
    {
        $uid = $r->user()->id;

        return ['data' => Template::whereNotNull('collaborators')->latest('updated_at')->get(['id', 'name', 'channel', 'subject', 'collaborators', 'updated_at'])
            ->filter(fn ($t) => in_array($uid, array_map('intval', $t->collaborators ?? []), true))->map(fn ($t) => $t->makeHidden('collaborators'))->values()];
    }

    public function storeTemplate(Request $r)
    {
        $d = $this->content($r, ['name' => 'required|string|max:190', 'layout' => 'nullable|string|max:40', 'category' => 'nullable|string|max:60'] + $this->contentRules());
        if (! empty($d['layout']) && ($l = EmailLayouts::find($d['layout']))) {
            $d += ['subject' => $l['subject'], 'preheader' => $l['preheader'], 'blocks' => $l['blocks'], 'style' => $l['style']];
        } elseif (! empty($d['layout']) && ($t = EmailLayouts::findText($d['layout']))) {
            // Message SMS / WhatsApp prêt à l'emploi
            $d += ['text' => $t['text']];
        }
        unset($d['layout']);

        return response()->json(Template::create($d), 201);
    }

    public function updateTemplate(Request $r, int $id)
    {
        $t = Template::findOrFail($id);
        $this->canEditTemplate($r, $t);
        $t->update($this->content($r, $this->contentRules() + ['category' => 'nullable|string|max:60']));
        // Campagnes non envoyées créées depuis ce modèle : mises à jour avec lui
        $n = 0;
        foreach (Campaign::where('template_id', $t->id)->whereIn('status', ['draft', 'scheduled'])->get() as $c) {
            $c->update(collect(Template::CONTENT)->mapWithKeys(fn ($k) => [$k => $t->{$k}])->all());
            $n++;
        }

        return $t->setAttribute('campaigns_updated', $n);
    }

    /** Modèle mis à la corbeille (supprimé définitivement après 30 jours). */
    public function destroyTemplate(Request $r, int $id)
    {
        $t = Template::withTrashed()->findOrFail($id);
        if ($t->trashed() || $r->boolean('force')) {
            $t->forceDelete();

            return ['ok' => true, 'deleted' => 'forever'];
        }
        $t->delete();

        return ['ok' => true, 'deleted' => 'trash'];
    }

    public function restoreTemplate(int $id)
    {
        $t = Template::onlyTrashed()->findOrFail($id);
        $t->restore();

        return $t;
    }

    // ---------- Campagnes ----------

    public function campaign(int $id)
    {
        $c = Campaign::findOrFail($id);
        if (in_array($c->status, ['sending', 'sent', 'cancelled'], true)) {
            $c->refreshStats(); // ouvertures, clics et désinscriptions arrivent après l'envoi
        }
        $failed = CampaignMessage::where('campaign_id', $c->id)->where('status', 'failed')->limit(20)->get(['to', 'error']);
        $links = Click::where('campaign_id', $c->id)->selectRaw('url, COUNT(*) as clicks, COUNT(DISTINCT message_id) as people')->groupBy('url')->orderByDesc('clicks')->limit(30)->get();
        $variants = null;
        if (! empty($c->ab['status'])) {
            foreach (['A', 'B'] as $v) {
                $q = fn () => CampaignMessage::where('campaign_id', $c->id)->where('variant', $v)->where('status', 'sent');
                $sent = $q()->count();
                $variants[$v] = ['subject' => $v === 'A' ? $c->subject : ($c->ab['subject_b'] ?? ''), 'sent' => $sent, 'opened' => $q()->whereNotNull('opened_at')->count(), 'clicked' => $q()->whereNotNull('clicked_at')->count()];
            }
        }
        // Ouvertures heure par heure sur les 48 premières heures (heures sans ouverture incluses)
        $timeline = [];
        if ($c->started_at) {
            $counts = CampaignMessage::where('campaign_id', $c->id)->whereNotNull('opened_at')->get(['opened_at'])
                ->groupBy(fn ($m) => $m->opened_at->format('Y-m-d H:00'))->map->count();
            if ($counts->isNotEmpty()) {
                $start = $c->started_at->copy()->startOfHour();
                $last = min(47, max(5, (int) $start->diffInHours(\Carbon\Carbon::parse($counts->keys()->max()))));
                for ($h = 0; $h <= $last; $h++) {
                    $k = $start->copy()->addHours($h)->format('Y-m-d H:00');
                    $timeline[$k] = $counts[$k] ?? 0;
                }
            }
        }

        $acc = $this->campaigns->senderAccount($c);

        return $c->toArray() + ['status_label' => Campaign::STATUSES[$c->status], 'recipients_estimate' => in_array($c->status, ['draft', 'scheduled'], true) ? $this->campaigns->recipients($c)->count() : null,
            'sender_email' => $acc?->email, 'sender_hourly' => $acc ? $this->campaigns->hourlyCap(app('tenant')) : null,
            'failures' => $failed, 'links' => $links, 'variants' => $variants, 'opens_timeline' => $timeline];
    }

    public function storeCampaign(Request $r)
    {
        $d = $this->content($r, ['name' => 'required|string|max:190', 'kind' => ['nullable', Rule::in(array_keys(Campaign::KINDS))], 'template_id' => 'nullable|integer', 'layout' => 'nullable|string|max:40',
            'copy_of' => 'nullable|integer', 'list_ids' => 'nullable|array', 'segment_ids' => 'nullable|array'] + $this->contentRules() + ['wa_template' => 'nullable|string|max:120', 'wa_language' => 'nullable|string|max:12', 'wa_params' => 'nullable|array|max:10', 'wa_params.*' => 'nullable|string|max:300', 'sender_account_id' => 'nullable|integer']);
        $this->checkSender($r, $d);
        if (! empty($d['template_id']) && ($t = Template::find($d['template_id']))) {
            $d += ['channel' => $t->channel, 'subject' => $t->subject, 'preheader' => $t->preheader, 'blocks' => $t->blocks, 'html' => $t->html, 'text' => $t->text, 'style' => $t->style];
        } elseif (! empty($d['layout']) && ($l = EmailLayouts::find($d['layout']))) {
            $d += ['channel' => 'email', 'subject' => $l['subject'], 'preheader' => $l['preheader'], 'blocks' => $l['blocks'], 'style' => $l['style']];
        } elseif (! empty($d['copy_of']) && ($src = Campaign::find($d['copy_of']))) {
            $d += ['wa_template' => $src->wa_template, 'wa_language' => $src->wa_language, 'wa_params' => $src->wa_params, 'channel' => $src->channel, 'subject' => $src->subject, 'preheader' => $src->preheader, 'blocks' => $src->blocks, 'html' => $src->html, 'text' => $src->text, 'style' => $src->style, 'list_ids' => $src->list_ids, 'segment_ids' => $src->segment_ids];
        }
        $tplId = isset($t) && ! empty($d['template_id']) ? $t->id : null;
        unset($d['template_id'], $d['layout'], $d['copy_of']);

        // Campagne liée à son modèle : une modification du modèle s'y reporte tant qu'elle n'est pas envoyée
        return response()->json(Campaign::create($d + ['user_id' => $r->user()->id, 'status' => 'draft', 'template_id' => $tplId]), 201);
    }

    public function updateCampaign(Request $r, int $id)
    {
        $c = Campaign::findOrFail($id);
        if (! in_array($c->status, ['draft', 'scheduled'], true)) {
            return $this->fail('Une campagne envoyée ne peut plus être modifiée (dupliquez-la).');
        }
        $d = $this->content($r, ['kind' => ['nullable', Rule::in(array_keys(Campaign::KINDS))], 'list_ids' => 'nullable|array', 'list_ids.*' => 'integer', 'segment_ids' => 'nullable|array', 'segment_ids.*' => 'integer',
            'ab' => 'nullable|array', 'ab.enabled' => 'nullable|boolean', 'ab.subject_b' => 'nullable|string|max:190', 'ab.percent' => 'nullable|integer|min:5|max:50',
            'ab.wait_hours' => 'nullable|integer|min:1|max:72', 'ab.metric' => 'nullable|in:open,click'] + $this->contentRules() + ['wa_template' => 'nullable|string|max:120', 'wa_language' => 'nullable|string|max:12', 'wa_params' => 'nullable|array|max:10', 'wa_params.*' => 'nullable|string|max:300', 'sender_account_id' => 'nullable|integer']);
        if (array_key_exists('sender_account_id', $d) && (int) ($d['sender_account_id'] ?? 0) !== (int) $c->sender_account_id) {
            $this->checkSender($r, $d);
        }
        // Contenu de la campagne retouché à la main : elle ne suit plus son modèle (sinon la retouche serait écrasée)
        if ($c->template_id) {
            foreach (Template::CONTENT as $k) {
                if (array_key_exists($k, $d) && json_encode($d[$k]) !== json_encode($c->{$k})) {
                    $d['template_id'] = null;
                    break;
                }
            }
        }
        $c->update($d);

        return $this->campaign($id);
    }

    /** Boîte d'envoi d'une campagne : une boîte YoMail de la personne (la sienne ou une boîte partagée avec elle). */
    protected function checkSender(Request $r, array $d): void
    {
        if (empty($d['sender_account_id'])) {
            return;
        }
        $acc = \App\Modules\Mailbox\Models\Account::forUser($r->user()->id)->whereKey($d['sender_account_id'])->first();
        abort_unless($acc, 422, 'Cette boîte mail ne vous est pas attribuée : choisissez l\'une de vos boîtes YoMail ou l\'adresse par défaut.');
        abort_if($acc->provider === 'microsoft', 422, 'Les boîtes Microsoft 365 ne peuvent pas encore envoyer de campagnes : choisissez l\'adresse par défaut.');
    }

    /** Adresses d'envoi possibles pour les campagnes e-mail : l'adresse par défaut de la société et les boîtes YoMail de la personne. */
    public function senders(Request $r)
    {
        $company = app('tenant');
        $default = null;
        try {
            $row = app(MessagingService::class)->usable($company, 'email');
            if ($row) {
                $cfg = (array) (\App\Models\MessagingChannel::withoutGlobalScopes()->where(['company_id' => $company->id, 'channel' => 'email'])->first()?->settings ?? []);
                $default = $row === 'platform' ? ['label' => 'Serveur d\'e-mail de l\'ERP', 'email' => $cfg['reply_to'] ?? $company->email] : ['label' => $cfg['from_name'] ?? $company->name, 'email' => $cfg['from_email'] ?? null];
            }
        } catch (\Throwable) {
        }
        $accounts = class_exists(\App\Modules\Mailbox\Models\Account::class) && \Illuminate\Support\Facades\Schema::hasTable('mb_accounts')
            ? \App\Modules\Mailbox\Models\Account::forUser($r->user()->id)->where('provider', '!=', 'microsoft')->orderBy('email')->get(['id', 'email', 'display_name', 'user_id'])
                ->map(fn ($a) => ['id' => $a->id, 'email' => $a->email, 'name' => $a->display_name, 'shared' => $a->user_id === null])->values()
            : [];

        return ['default' => $default, 'accounts' => $accounts, 'hourly' => app(CampaignService::class)->hourlyCap($company)];
    }

    public function duplicate(int $id)
    {
        $c = Campaign::findOrFail($id)->replicate(['status', 'scheduled_at', 'started_at', 'sent_at', 'stats']);
        $c->ab = ! empty($c->ab) ? array_intersect_key((array) $c->ab, array_flip(['enabled', 'subject_b', 'percent', 'wait_hours', 'metric'])) : null;
        $c->name .= ' (copie)';
        $c->status = 'draft';
        $c->save();

        return response()->json($c, 201);
    }

    /** Campagne mise à la corbeille (supprimée définitivement après 30 jours) ; dans la corbeille, suppression définitive. */
    public function destroyCampaign(Request $r, int $id)
    {
        $c = Campaign::withTrashed()->findOrFail($id);
        if ($c->status === 'sending') {
            return $this->fail('Annulez d\'abord l\'envoi en cours.');
        }
        if ($c->trashed() || $r->boolean('force')) {
            CampaignMessage::where('campaign_id', $c->id)->delete();
            $c->forceDelete();

            return ['ok' => true, 'deleted' => 'forever'];
        }
        if ($c->status === 'scheduled') {
            $c->status = 'draft'; // une campagne programmée mise à la corbeille ne part pas
            $c->scheduled_at = null;
            $c->save();
        }
        $c->delete();

        return ['ok' => true, 'deleted' => 'trash'];
    }

    public function restoreCampaign(int $id)
    {
        $c = Campaign::onlyTrashed()->findOrFail($id);
        $c->restore();

        return $c;
    }

    public function send(Request $r, int $id)
    {
        $c = Campaign::findOrFail($id);
        $d = $r->validate(['scheduled_at' => 'nullable|date|after:now']);
        try {
            if (! empty($d['scheduled_at'])) {
                if ($this->campaigns->recipients($c)->isEmpty()) {
                    return $this->fail('Aucun destinataire joignable dans les listes choisies.');
                }
                $c->update(['status' => 'scheduled', 'scheduled_at' => $d['scheduled_at']]);
            } else {
                $this->campaigns->launch($c);
            }
        } catch (\DomainException $e) {
            return $this->fail($e->getMessage());
        }
        ActivityLog::record('marketing.campaign.'.(! empty($d['scheduled_at']) ? 'scheduled' : 'sent'), $c);

        return $this->campaign($id);
    }

    public function cancel(int $id)
    {
        $c = Campaign::findOrFail($id);
        if (! in_array($c->status, ['scheduled', 'sending'], true)) {
            return $this->fail('Rien à annuler.');
        }
        CampaignMessage::where('campaign_id', $c->id)->whereIn('status', ['queued', 'held'])->delete();
        $c->update(['status' => $c->status === 'scheduled' ? 'draft' : 'cancelled', 'scheduled_at' => null]);
        $c->refreshStats();

        return $this->campaign($id);
    }

    public function test(Request $r, int $id)
    {
        $c = Campaign::findOrFail($id);
        $d = $r->validate(['to' => 'required|string|max:4000']);

        return $this->sendTests($c, $d['to']);
    }

    /** Essai vers une ou plusieurs adresses / numéros (séparés par virgule, point-virgule ou retour à la ligne ; 20 au plus). */
    protected function sendTests(Campaign $c, string $to)
    {
        $list = array_values(array_unique(array_filter(array_map('trim', preg_split('/[,;\n]+/', $to)))));
        if (! $list) {
            return $this->fail('Indiquez au moins un destinataire.');
        }
        if (count($list) > 20) {
            return $this->fail('20 destinataires au plus pour un essai.');
        }
        $ok = 0;
        $errors = [];
        foreach ($list as $one) {
            try {
                $res = $this->campaigns->test($c, $one);
                $res->ok ? $ok++ : $errors[] = $one.' : '.$res->error;
            } catch (\DomainException $e) {
                $errors[] = $one.' : '.$e->getMessage();
            }
        }
        if ($ok === 0) {
            return $this->fail('Échec : '.implode(' · ', $errors));
        }

        return ['ok' => true, 'sent' => $ok, 'failed' => $errors];
    }

    /** Envoi d'essai d'un modèle (contenu en cours d'édition), sans créer de campagne. */
    public function testTemplate(Request $r, int $id)
    {
        $t = Template::findOrFail($id);
        $this->canEditTemplate($r, $t);
        $d = $r->validate(['to' => 'required|string|max:4000']) + $this->content($r, $this->contentRules());
        $c = new Campaign(['name' => $t->name, 'channel' => $t->channel]);
        foreach (Template::CONTENT as $k) {
            $c->{$k} = array_key_exists($k, $d) ? $d[$k] : $t->{$k};
        }
        $c->id = 0;

        return $this->sendTests($c, $d['to']);
    }

    /** Suggestions de destinataires d'essai : collègues et contacts dont l'e-mail, le nom ou le numéro commence par la saisie. */
    public function testSuggestions(Request $r)
    {
        $q = trim((string) $r->query('q', ''));
        $phone = $r->query('channel') && $r->query('channel') !== 'email';
        $col = $phone ? 'phone' : 'email';
        $users = User::where('company_id', app('tenant')->id)->where('is_active', true)->whereNotNull($col)
            ->when($q !== '', fn ($w) => $w->where(fn ($x) => $x->where('name', 'like', "%$q%")->orWhere($col, 'like', "%$q%")))
            ->orderBy('name')->limit(30)->get(['id', 'name', $col])->map(fn ($u) => ['name' => $u->name, 'to' => $u->{$col}, 'colleague' => true]);
        // Contacts marketing : seulement pour qui a accès au marketing (un collaborateur de modèle ne voit que ses collègues)
        $contacts = $q === '' || ! $r->user()->hasPermission('marketing.view|marketing.manage') ? collect() : Contact::whereNotNull($col)
            ->where(fn ($x) => $x->where($col, 'like', "%$q%")->orWhere('first_name', 'like', "%$q%")->orWhere('last_name', 'like', "%$q%")->orWhere('company_name', 'like', "%$q%"))
            ->limit(15)->get()->map(fn ($c) => ['name' => trim($c->first_name.' '.$c->last_name) ?: $c->company_name, 'to' => $c->{$col}, 'colleague' => false]);

        return ['data' => $users->concat($contacts)->unique('to')->values()];
    }

    /** Aperçu dans le navigateur (lien valable 1 h). */
    public function preview(Request $r)
    {
        $d = $this->content($r, $this->contentRules());
        $html = (new EmailRenderer(app('tenant')))->render($d['blocks'] ?? [], $d['html'] ?? null, $d['style'] ?? null,
            ['prenom' => 'Awa', 'nom' => 'Koné', 'nom_complet' => 'Awa Koné', 'societe' => 'Société exemple', 'email' => 'awa@exemple.ci', 'telephone' => '+225 07 00 00 00 00', 'subject' => $d['subject'] ?? ''], $d['preheader'] ?? null);
        $key = Str::random(40);
        Cache::put('mk_preview_'.$key, $html, 3600);

        return ['url' => url('/m/preview/'.$key), 'html' => $html];
    }

    /** Aperçu navigateur depuis un modèle partagé (collègue ajouté sans droit sur le marketing). */
    public function previewShared(Request $r, int $id)
    {
        $this->canEditTemplate($r, Template::findOrFail($id), view: true);

        return $this->preview($r);
    }

    public function attach(Request $r, int $id)
    {
        $c = Campaign::findOrFail($id);
        $r->validate(['file' => 'required|file|max:10240|mimes:pdf,jpg,jpeg,png,doc,docx,xls,xlsx,ppt,pptx']);
        $f = $r->file('file');
        $path = $f->storeAs('marketing/'.app('tenant')->id, Str::random(16).'.'.($f->extension() ?: 'bin'), 'local');
        $c->update(['attachments' => array_values(array_merge((array) $c->attachments, [['name' => $f->getClientOriginalName(), 'path' => $path, 'mime' => $f->getMimeType(), 'size' => $f->getSize()]]))]);

        return $this->campaign($id);
    }

    public function detach(Request $r, int $id)
    {
        $c = Campaign::findOrFail($id);
        $path = (string) $r->input('path');
        $c->update(['attachments' => array_values(array_filter((array) $c->attachments, fn ($a) => $a['path'] !== $path))]);

        return $this->campaign($id);
    }

    /** Images des modèles (hébergées pour être visibles dans les messageries). */
    public function image(Request $r)
    {
        $r->validate(['image' => 'required|image|mimes:png,jpg,jpeg,gif,webp|max:4096']);
        $dir = public_path('uploads/marketing/'.app('tenant')->id);
        File::ensureDirectoryExists($dir);
        $name = Str::random(20).'.'.$r->file('image')->extension();
        $r->file('image')->move($dir, $name);

        return ['url' => url('uploads/marketing/'.app('tenant')->id.'/'.$name)];
    }
}
