<?php

namespace App\Modules\Evenements;

use App\Http\Controllers\Controller;
use App\Models\Company;
use App\Modules\Evenements\Models\Booking;
use App\Modules\Evenements\Models\Event;
use App\Modules\Evenements\Models\Package;
use App\Modules\Evenements\Models\Space;
use Illuminate\Http\Request;

/** Page publique d'un événement : plan des stands libres et demande de réservation par l'exposant. */
class PublicEventController extends Controller
{
    public function __construct(private EventService $svc) {}

    protected function load(string $token): array
    {
        abort_unless(strlen($token) >= 32, 404);
        $e = Event::withoutGlobalScopes()->where('public_token', $token)->whereNull('deleted_at')->first();
        abort_unless($e && $e->public_enabled && in_array($e->status, ['open', 'closed'], true), 404);
        $c = Company::find($e->company_id);
        abort_unless($c && $c->status !== 'suspended' && $c->hasModule('evenements'), 404);
        app()->instance('tenant', $c);

        return [$c, Event::find($e->id)];
    }

    /** Événement trouvé par son lien, même sans page publique de réservation (espace exposant, programme). */
    protected function loadAny(string $token): array
    {
        abort_unless(strlen($token) >= 32, 404);
        $e = Event::withoutGlobalScopes()->where('public_token', $token)->whereNull('deleted_at')->first();
        abort_unless($e, 404);
        $c = Company::find($e->company_id);
        abort_unless($c && $c->status !== 'suspended' && $c->hasModule('evenements'), 404);
        app()->instance('tenant', $c);

        return [$c, Event::find($e->id)];
    }

    protected function cur(Company $c, Event $e): string
    {
        return in_array($e->currency ?: $c->currency, ['XOF', 'XAF'], true) ? 'F CFA' : ($e->currency ?: $c->currency);
    }

    public function show(string $token)
    {
        [$c, $e] = $this->load($token);
        $spaces = Space::where('event_id', $e->id)->orderBy('code')->get();
        $taken = [];
        foreach (Booking::where('event_id', $e->id)->whereIn('status', Booking::ACTIVE)->get(['space_ids', 'status']) as $b) {
            foreach ($b->space_ids ?? [] as $sid) {
                $taken[$sid] = true;
            }
        }
        $packages = Package::where('event_id', $e->id)->where('active', true)->where('online', true)->orderBy('sort')->orderBy('name')->get()
            ->map(fn ($p) => ['p' => $p, 'left' => $p->quantity === null ? null : max(0, $p->quantity - $p->sold())]);

        return response()->view('evenements.show', [
            'company' => $c, 'event' => $e, 'spaces' => $spaces, 'taken' => $taken, 'packages' => $packages, 'floor' => $this->svc->floorPlan($e, true),
            'cur' => in_array($e->currency ?: $c->currency, ['XOF', 'XAF'], true) ? 'F CFA' : ($e->currency ?: $c->currency),
            'ok' => session('ok'), 'error' => session('error'),
        ])->header('X-Robots-Tag', 'noindex');
    }

    /** Suivi de la demande par l'exposant : état, acompte à payer en ligne. */
    public function booking(string $token, string $btoken)
    {
        [$c, $e] = $this->load($token);
        abort_unless(strlen($btoken) >= 32, 404);
        $b = Booking::where('event_id', $e->id)->where('public_token', $btoken)->first();
        abort_unless($b, 404);
        $a = $b->amounts($e);

        return response()->view('evenements.booking', ['company' => $c, 'event' => $e, 'b' => $b, 'a' => $a, 'codes' => $this->svc->spaceCodes($b),
            'payUrl' => $this->svc->payUrl($b), 'invoices' => $b->invoices(),
            'cur' => in_array($e->currency ?: $c->currency, ['XOF', 'XAF'], true) ? 'F CFA' : ($e->currency ?: $c->currency)])->header('X-Robots-Tag', 'noindex');
    }

    /** Espace de l'exposant / sponsor : il présente son entreprise (logo, texte, liens) pour l'annuaire de l'événement. */
    public function space(string $token, string $btoken)
    {
        [$c, $e] = $this->loadAny($token);
        $b = $this->bookingFor($e, $btoken);
        if (! $b->space_enabled) {
            return response()->view('evenements.space_off', ['company' => $c, 'event' => $e, 'b' => $b], 403)->header('X-Robots-Tag', 'noindex');
        }
        $this->svc->touchSpaceLogin($b);
        $a = $b->amounts($e);
        $invoices = collect($b->invoices())->where('status', '!=', 'cancelled')->values();
        $paid = round((float) $invoices->sum('amount_paid'), 2);
        $packages = collect($b->items ?? [])->map(fn ($i) => $i['name'].($i['quantity'] > 1 ? ' × '.$i['quantity'] : ''))->all();

        return response()->view('evenements.space', ['company' => $c, 'event' => $e, 'b' => $b, 'p' => (array) $b->profile, 'logo' => $this->svc->logoUrl($b),
            'codes' => $this->svc->spaceCodes($b), 'saved' => session('saved'), 'sent' => session('sent'), 'error' => session('error'),
            'directory' => $e->public_enabled ? url('/salon/'.$token.'/exposants') : null,
            'programme' => $e->program_public && ($e->program_pdf_path || \App\Modules\Evenements\Models\ProgramItem::where('event_id', $e->id)->exists()) ? url('/salon/'.$token.'/programme') : null,
            'a' => $a, 'paid' => $paid, 'due' => max(0, round($a['total'] - $paid, 2)), 'invoices' => $invoices, 'payUrl' => $this->svc->payUrl($b), 'packages' => $packages,
            'benefits' => $this->svc->benefits($b), 'messages' => $this->svc->messages($b), 'cur' => $this->cur($c, $e),
            'categoryLabel' => \App\Modules\Evenements\EventAccess::LISTS[$b->category ?: 'exposant'] ?? 'Exposants',
        ])->header('X-Robots-Tag', 'noindex')->header('Referrer-Policy', 'no-referrer');
    }

    public function saveSpace(Request $r, string $token, string $btoken)
    {
        [, $e] = $this->loadAny($token);
        $b = $this->bookingFor($e, $btoken);
        abort_unless($b->space_enabled, 403);
        $r->validate(['logo' => 'nullable|file|max:2048', 'website' => 'max:300'] + array_fill_keys(EventService::PROFILE_FIELDS, 'nullable|string|max:4000'));
        try {
            $this->svc->saveProfile($b, $r->only(EventService::PROFILE_FIELDS), $r->file('logo'), $b->status === 'confirmed' ? $r->boolean('published') : false);
            $b->logSyncChange('upsert');
            $this->svc->shareActivity($b->fresh(), 'a complété sa fiche :', $r->file('logo') ? 'logo et informations' : 'informations', 'profile', $b->contact_name ?: $b->exhibitor_name);
        } catch (\DomainException $ex) {
            return back()->withInput()->with('error', $ex->getMessage());
        }

        return redirect('/salon/'.$token.'/r/'.$btoken.'/espace#fiche')->with('saved', true);
    }

    /** Message de l'exposant à l'équipe (assistance). */
    public function spaceMessage(Request $r, string $token, string $btoken)
    {
        [, $e] = $this->loadAny($token);
        $b = $this->bookingFor($e, $btoken);
        abort_unless($b->space_enabled, 403);
        $v = $r->validate(['body' => 'required|string|max:3000', 'website' => 'max:0'], ['body.required' => 'Écrivez votre message.']);
        $this->svc->exhibitorMessage($b, trim($v['body']));

        return redirect('/salon/'.$token.'/r/'.$btoken.'/espace#support')->with('sent', true);
    }

    /** Programme de l'événement pour les visiteurs (structuré et / ou PDF). */
    public function programme(string $token)
    {
        [$c, $e] = $this->loadAny($token);
        abort_unless($e->program_public && $e->status !== 'draft', 404);
        $days = $this->svc->program($e);
        abort_unless($days || $e->program_pdf_path, 404);

        return response()->view('evenements.programme', ['company' => $c, 'event' => $e, 'days' => $days, 'kinds' => \App\Modules\Evenements\Models\ProgramItem::KINDS,
            'pdf' => $e->program_pdf_path ? url('/salon/'.$token.'/programme.pdf') : null,
            'ticketing' => $e->ticketing_enabled ? url('/billetterie/'.$token) : null,
            'directory' => $e->public_enabled ? url('/salon/'.$token.'/exposants') : null]);
    }

    /** Plan interactif pour les visiteurs : espaces, stands et exposants (fiches publiées), recherche. */
    public function floorPlan(string $token)
    {
        [$c, $e] = $this->loadAny($token);
        abort_unless($e->status !== 'draft', 404);
        $plan = $this->svc->floorPlan($e, true);
        abort_unless(collect($plan['halls'])->sum(fn ($h) => count($h['spaces']) + count($h['items'])) > 0 || collect($plan['halls'])->whereNotNull('bg_url')->isNotEmpty(), 404);

        return response()->view('evenements.plan', ['company' => $c, 'event' => $e, 'plan' => $plan,
            'programme' => $e->program_public && ($e->program_pdf_path || \App\Modules\Evenements\Models\ProgramItem::where('event_id', $e->id)->exists()) ? url('/salon/'.$token.'/programme') : null,
            'directory' => $e->public_enabled ? url('/salon/'.$token.'/exposants') : null,
            'ticketing' => $e->ticketing_enabled ? url('/billetterie/'.$token) : null]);
    }

    public function programmePdf(string $token)
    {
        [, $e] = $this->loadAny($token);
        abort_unless($e->program_public && $e->status !== 'draft' && $e->program_pdf_path && \Illuminate\Support\Facades\Storage::disk('local')->exists($e->program_pdf_path), 404);

        return response(\Illuminate\Support\Facades\Storage::disk('local')->get($e->program_pdf_path), 200, [
            'Content-Type' => 'application/pdf', 'Content-Disposition' => 'inline; filename="programme-'.\Illuminate\Support\Str::slug($e->name).'.pdf"', 'X-Robots-Tag' => 'noindex']);
    }

    /** Accès exposant : page de connexion (le lien personnel est renvoyé par e-mail ou WhatsApp). */
    public function login(Request $r)
    {
        // Installation d'une seule société (chez le client) : ses couleurs ; plateforme partagée : nom du logiciel
        $only = Company::query()->where('status', '!=', 'suspended')->limit(2)->get();
        $company = $only->count() === 1 ? $only->first() : new Company(['name' => config('erp.name')]);

        return response()->view('evenements.login', ['company' => $company, 'sent' => session('sent')])->header('X-Robots-Tag', 'noindex');
    }

    public function sendLogin(Request $r)
    {
        $v = $r->validate(['contact' => 'required|string|max:120', 'website' => 'max:0'], ['contact.required' => 'Indiquez votre e-mail ou votre téléphone.']);
        rescue(fn () => $this->svc->resendLinks(trim($v['contact'])), null, true);

        return redirect('/exposant')->with('sent', true);
    }

    /** Annuaire public des sponsors et exposants. */
    public function directory(string $token)
    {
        [$c, $e] = $this->load($token);

        return response()->view('evenements.directory', ['company' => $c, 'event' => $e, 'dir' => $this->svc->directory($e), 'token' => $token,
            'ticketing' => $e->ticketing_enabled ? url('/billetterie/'.$e->public_token) : null]);
    }

    protected function bookingFor(Event $e, string $btoken): Booking
    {
        abort_unless(strlen($btoken) >= 32, 404);
        $b = Booking::where('event_id', $e->id)->where('public_token', $btoken)->whereIn('status', Booking::ACTIVE)->first();
        abort_unless($b, 404);

        return $b;
    }

    public function store(Request $r, string $token)
    {
        [$c, $e] = $this->load($token);
        $d = $r->validate([
            'company' => 'required|string|max:255', 'name' => 'required|string|max:120', 'phone' => 'required|string|max:40',
            'email' => 'nullable|email|max:255', 'message' => 'nullable|string|max:1000', 'spaces' => 'nullable|array|max:20', 'spaces.*' => 'uuid',
            'packages' => 'nullable|array|max:50', 'packages.*' => 'nullable|integer|min:0|max:50', 'website' => 'max:0',
        ], ['company.required' => 'Indiquez le nom de votre entreprise.', 'name.required' => 'Indiquez votre nom.', 'phone.required' => 'Indiquez votre téléphone.']);
        if (empty($d['spaces']) && ! array_filter($d['packages'] ?? [])) {
            return back()->withInput()->with('error', 'Choisissez au moins un stand ou une offre.');
        }
        try {
            $b = $this->svc->publicRequest($e, $d);
        } catch (\DomainException $ex) {
            return back()->withInput()->with('error', $ex->getMessage());
        }

        if ($b->deposit_invoice_id || $b->balance_invoice_id) {
            return redirect('/salon/'.$token.'/r/'.$b->public_token);
        }

        return redirect('/salon/'.$token)->with('ok', 'Merci ! Votre demande '.$b->number.' est enregistrée : les emplacements sont réservés pour vous jusqu\'au '
            .$b->option_until->format('d/m/Y').'. Nous vous contactons très vite pour confirmer.');
    }
}
