<?php

namespace App\Modules\Evenements;

use App\Models\AppNotification;
use App\Models\Company;
use App\Models\User;
use App\Modules\Core\Models\Partner;
use App\Modules\Core\Models\TradeDocumentLine;
use App\Modules\Evenements\Models\Booking;
use App\Modules\Evenements\Models\Event;
use App\Modules\Evenements\Models\Package;
use App\Modules\Evenements\Models\Space;
use App\Modules\Ventes\Models\SalesDocument;
use App\Services\EntityWriter;
use Illuminate\Support\Str;

class EventService
{
    // ------------------------------------------------------------------ facturation

    public function afterBookingWrite(Booking $b, bool $creating): void
    {
        $b->refresh();
        if ($b->status === 'confirmed' && $b->deposit_invoice_id && ! $b->balance_invoice_id && SalesDocument::find($b->deposit_invoice_id)?->status === 'cancelled') {
            $b->forceFill(['deposit_invoice_id' => null])->save(); // acompte en ligne annulé (option expirée) : nouvel acompte
        }
        if ($b->status === 'confirmed' && ! $b->deposit_invoice_id && ! $b->balance_invoice_id) {
            $this->invoiceOnConfirm($b);
        }
        if ($b->status === 'cancelled') {
            $this->cancelInvoices($b);
        }
        // Quantités vendues des offres : resynchronisées
        foreach (Package::where('event_id', $b->event_id)->get() as $p) {
            $p->touch();
        }
        try {
            app(ProjectSales::class)->checkThresholds($b);
        } catch (\Throwable $e) {
            \Illuminate\Support\Facades\Log::warning('Alerte places : '.$e->getMessage());
        }
    }

    protected function currency(Event $e): string
    {
        return $e->currency ?: (app('tenant')->currency ?? 'XOF');
    }

    /** Lignes détaillées : emplacements puis offres. */
    public function detailLines(Booking $b, Event $e): array
    {
        $lines = [];
        foreach (Space::whereIn('id', $b->space_ids ?? [])->orderBy('code')->get() as $s) {
            $lines[] = ['description' => trim('Emplacement '.$s->code.($s->category ? ' — '.$s->category : '').($s->area ? ' ('.rtrim(rtrim(number_format($s->area, 2, ',', ''), '0'), ',').' m²)' : '').' — '.$e->name),
                'quantity' => 1, 'unit' => 'stand', 'unit_price' => (float) $s->price];
        }
        foreach ($b->items ?? [] as $it) {
            $lines[] = ['description' => $it['name'].' — '.$e->name, 'quantity' => $it['quantity'], 'unit_price' => (float) $it['unit_price']];
        }

        return array_map(fn ($l) => $l + ['id' => (string) Str::uuid(), 'tax_rate' => (float) $e->tax_rate, 'discount_percent' => (float) $b->discount_percent], $lines);
    }

    protected function createInvoice(Booking $b, Event $e, array $lines, string $note): string
    {
        \App\Support\ContactScope::attachToProject($b->partner_id, $e->ct_project_id ?? null);
        $id = (string) Str::uuid();
        $data = [
            'type' => 'invoice', 'partner_id' => $b->partner_id, 'date' => now()->toDateString(), 'reference' => $b->number,
            'currency' => $this->currency($e), 'status' => 'validated', 'lines' => $lines,
            'notes' => $e->name.' — '.$e->start_date->format('d/m/Y').($e->end_date->ne($e->start_date) ? ' au '.$e->end_date->format('d/m/Y') : '').($e->venue ? ', '.$e->venue : '')."\n".$note.($e->terms ? "\n".$e->terms : ''),
        ];
        if ($e->ct_project_id ?? null) {
            $data['ct_project_id'] = $e->ct_project_id; // vente rangée dans le projet de l'événement
        }
        SalesDocument::$systemWrite = true;
        try {
            $res = app(EntityWriter::class)->upsert(SalesDocument::class, $id, $data);
        } finally {
            SalesDocument::$systemWrite = false;
        }
        if ($res['status'] !== EntityWriter::APPLIED) {
            throw new \DomainException('Facture refusée : '.($res['message'] ?? ''));
        }

        return $id;
    }

    /** À la confirmation : acompte (ou facture complète si pas d'acompte). */
    public function invoiceOnConfirm(Booking $b): void
    {
        $e = $b->event;
        $a = $b->amounts($e);
        if ($a['total_ht'] <= 0) {
            return;
        }
        $pct = (float) $e->deposit_percent;
        if ($pct > 0 && $pct < 100) {
            $dec = TradeDocumentLine::decimalsFor($this->currency($e));
            $amount = round($a['total_ht'] * $pct / 100, $dec);
            $id = $this->createInvoice($b, $e, [[
                'id' => (string) Str::uuid(), 'description' => 'Acompte '.rtrim(rtrim(number_format($pct, 2, ',', ''), '0'), ',').' % — réservation '.$b->number.' — '.$e->name,
                'quantity' => 1, 'unit_price' => $amount, 'tax_rate' => (float) $e->tax_rate, 'discount_percent' => 0,
            ]], 'Acompte à la réservation '.$b->number.'. Solde facturé '.$e->balance_days.' jours avant l\'ouverture.');
            $b->forceFill(['deposit_invoice_id' => $id, 'last_error' => null])->save();
        } else {
            $id = $this->createInvoice($b, $e, $this->detailLines($b, $e), 'Réservation '.$b->number.'.');
            $b->forceFill(['balance_invoice_id' => $id, 'last_error' => null])->save();
        }
    }

    /** Acompte payé en ligne : l'option devient une réservation confirmée. */
    public function onDepositPaid(Booking $b): void
    {
        if (in_array($b->status, ['option', 'expired'], true)) {
            Booking::$systemWrite = true;
            try {
                $res = app(EntityWriter::class)->upsert(Booking::class, $b->id, ['status' => 'confirmed']);
            } finally {
                Booking::$systemWrite = false;
            }
            if ($res['status'] === EntityWriter::APPLIED) {
                $this->notifyStaff($b->fresh(), 'Acompte payé en ligne, réservation confirmée', false);
            } else {
                $b->forceFill(['last_error' => mb_substr('Acompte payé mais confirmation impossible : '.$res['message'], 0, 255)])->save();
                $this->notifyStaff($b->fresh(), 'Acompte payé : confirmation à vérifier', false);
            }
        }
    }

    public function payUrl(Booking $b): ?string
    {
        $doc = $b->deposit_invoice_id ? SalesDocument::find($b->deposit_invoice_id) : null;

        return $doc && $doc->status === 'validated' && $doc->payment_status !== 'paid' ? \App\Payments\InvoicePayments::url(app(\App\Payments\InvoicePayments::class)->link($doc)) : null;
    }

    /** Facture de solde : détail complet moins l'acompte facturé. */
    public function invoiceBalance(Booking $b): SalesDocument
    {
        if ($b->status !== 'confirmed') {
            throw new \DomainException('Seule une réservation confirmée se facture.');
        }
        if ($b->balance_invoice_id) {
            throw new \DomainException('Le solde est déjà facturé.');
        }
        $e = $b->event;
        $lines = $this->detailLines($b, $e);
        $dep = $b->deposit_invoice_id ? SalesDocument::find($b->deposit_invoice_id) : null;
        if ($dep && $dep->status !== 'cancelled') {
            $lines[] = ['id' => (string) Str::uuid(), 'description' => 'Acompte déjà facturé ('.$dep->number.')', 'quantity' => -1, 'unit_price' => (float) $dep->subtotal,
                'tax_rate' => (float) $e->tax_rate, 'discount_percent' => 0];
        }
        $id = $this->createInvoice($b, $e, $lines, 'Solde de la réservation '.$b->number.'.');
        $b->forceFill(['balance_invoice_id' => $id, 'last_error' => null])->save();

        return SalesDocument::find($id);
    }

    public function assertCancellable(Booking $b): void
    {
        foreach (SalesDocument::whereIn('id', array_filter([$b->deposit_invoice_id, $b->balance_invoice_id]))->get() as $d) {
            if ($d->status !== 'cancelled' && (float) $d->amount_paid > 0) {
                throw new \DomainException('La facture '.$d->number.' a reçu des paiements : établissez un avoir avant d\'annuler la réservation.');
            }
        }
    }

    protected function cancelInvoices(Booking $b): void
    {
        foreach (SalesDocument::whereIn('id', array_filter([$b->deposit_invoice_id, $b->balance_invoice_id]))->get() as $d) {
            if (in_array($d->status, ['validated', 'draft'], true) && (float) $d->amount_paid == 0.0) {
                SalesDocument::$systemWrite = true;
                try {
                    $res = app(EntityWriter::class)->upsert(SalesDocument::class, $d->id, ['status' => 'cancelled']);
                } finally {
                    SalesDocument::$systemWrite = false;
                }
                if ($res['status'] !== EntityWriter::APPLIED) {
                    throw new \DomainException('Annulation de la facture '.$d->number.' impossible : '.($res['message'] ?? ''));
                }
            }
        }
    }

    // ------------------------------------------------------------------ tâches quotidiennes

    /** Options expirées, soldes à facturer, options qui expirent demain. */
    public function runDaily(Company $company, ?string $today = null): array
    {
        $today ??= now()->toDateString();
        $out = ['expired' => 0, 'balances' => 0, 'errors' => 0];
        foreach (Booking::where('status', 'option')->whereNotNull('option_until')->where('option_until', '<', $today)->get() as $b) {
            $b->status = 'expired';
            $b->save();
            $this->cancelInvoices($b); // acompte en ligne non payé
            $out['expired']++;
            $this->notifyStaff($b, 'Option expirée, emplacements libérés', false);
        }
        foreach (Booking::where('status', 'option')->where('option_until', now()->parse($today)->addDay()->toDateString())->get() as $b) {
            $this->notifyStaff($b, 'Option à confirmer avant demain', false);
        }
        $events = Event::whereIn('status', ['open', 'closed'])->get()->filter(fn ($e) => $e->start_date->copy()->subDays($e->balance_days)->toDateString() <= $today && $e->end_date->toDateString() >= $today);
        foreach ($events as $e) {
            foreach (Booking::where('event_id', $e->id)->where('status', 'confirmed')->whereNotNull('deposit_invoice_id')->whereNull('balance_invoice_id')->get() as $b) {
                try {
                    $this->invoiceBalance($b);
                    $out['balances']++;
                } catch (\DomainException $ex) {
                    $b->forceFill(['last_error' => mb_substr($ex->getMessage(), 0, 255)])->save();
                    $out['errors']++;
                }
            }
        }

        return $out;
    }

    public function notifyStaff(Booking $b, string $title, bool $excludeActor = true): void
    {
        $company = app('tenant');
        $e = $b->event;
        $users = User::where('company_id', $company->id)->where('is_active', true)->get()->filter(fn ($u) => ($u->hasPermission('evenements.manage') || $u->hasPermission('evenements.sell')) && EventAccess::canSee($b, $u, $e))->pluck('id');
        AppNotification::send($company->id, $users, 'event_booking', $title.' : '.($b->exhibitor_name ?: $b->partner_name),
            trim($b->number.' · '.($e?->name ?? '').' · '.$this->spaceCodes($b)), 'evenements', $b->id, $excludeActor ? auth()->id() : null);
    }

    public function spaceCodes(Booking $b): string
    {
        return Space::whereIn('id', $b->space_ids ?? [])->orderBy('code')->pluck('code')->implode(', ');
    }

    // ------------------------------------------------------------------ statistiques

    public function stats(Event $e): array
    {
        $spaces = Space::where('event_id', $e->id)->get();
        $bookings = Booking::where('event_id', $e->id)->get();
        $byId = $spaces->keyBy('id');
        foreach ($bookings as $b) {
            $b->setRelation('spacesMemo', collect($b->space_ids ?? [])->map(fn ($id) => $byId[$id] ?? null)->filter()->values());
        }
        $active = $bookings->whereIn('status', Booking::ACTIVE);
        $taken = [];
        foreach ($active as $b) {
            foreach ($b->space_ids ?? [] as $sid) {
                $taken[$sid] = $b->status;
            }
        }
        $sellable = $spaces->where('blocked', false);
        $byCat = [];
        foreach ($sellable as $s) {
            $k = $s->category ?: 'Sans catégorie';
            $byCat[$k] ??= ['category' => $k, 'total' => 0, 'confirmed' => 0, 'option' => 0, 'free' => 0, 'revenue' => 0.0];
            $byCat[$k]['total']++;
            $st = $taken[$s->id] ?? 'free';
            $byCat[$k][$st]++;
            if ($st === 'confirmed') {
                $byCat[$k]['revenue'] += (float) $s->price;
            }
        }
        $sum = fn ($set) => round($set->sum(fn ($b) => $b->amounts($e)['total_ht']), 2);
        $confirmed = $active->where('status', 'confirmed');
        $invoiced = 0.0;
        $paid = 0.0;
        foreach ($confirmed as $b) {
            foreach ($b->invoices() as $i) {
                if ($i['status'] !== 'cancelled') {
                    $invoiced += $i['total'];
                    $paid += $i['amount_paid'];
                }
            }
        }
        $area = (float) $sellable->sum('area');
        $areaTaken = (float) $sellable->filter(fn ($s) => isset($taken[$s->id]))->sum('area');
        $packages = Package::where('event_id', $e->id)->orderBy('sort')->get()->map(fn ($p) => ['id' => $p->id, 'name' => $p->name, 'kind' => $p->kind, 'quantity' => $p->quantity, 'sold' => $p->sold()]);

        return [
            'spaces' => $sellable->count(), 'blocked' => $spaces->count() - $sellable->count(),
            'confirmed_spaces' => $sellable->filter(fn ($s) => ($taken[$s->id] ?? null) === 'confirmed')->count(),
            'option_spaces' => $sellable->filter(fn ($s) => ($taken[$s->id] ?? null) === 'option')->count(),
            'free_spaces' => $sellable->filter(fn ($s) => ! isset($taken[$s->id]))->count(),
            'occupancy' => $sellable->count() ? round(100 * $sellable->filter(fn ($s) => isset($taken[$s->id]))->count() / $sellable->count(), 1) : 0,
            'area' => round($area, 2), 'area_taken' => round($areaTaken, 2),
            'exhibitors' => $confirmed->pluck('partner_id')->unique()->count(), 'checked_in' => $confirmed->whereNotNull('checked_in_at')->count(),
            'revenue_confirmed' => $sum($confirmed), 'revenue_options' => $sum($active->where('status', 'option')),
            'invoiced' => round($invoiced, 2), 'paid' => round($paid, 2),
            'options_expiring' => $active->where('status', 'option')->filter(fn ($b) => $b->option_until && $b->option_until->lte(now()->addDays(2)))->count(),
            'by_category' => array_values($byCat), 'packages' => $packages,
            'currency' => $this->currency($e),
        ];
    }

    /**
     * Plan des stands avec l'état de chacun : libre, bloqué, option, réservé (confirmé, non soldé), payé.
     */
    public function planState(Event $e): array
    {
        $bookings = Booking::where('event_id', $e->id)->whereIn('status', Booking::ACTIVE)->get();
        $byspace = [];
        foreach ($bookings as $b) {
            foreach ($b->space_ids ?? [] as $sid) {
                $byspace[$sid] = $b;
            }
        }
        $pay = [];
        foreach ($bookings as $b) {
            $inv = collect($b->invoices())->where('status', '!=', 'cancelled');
            $total = $b->amounts($e)['total'];
            $paid = (float) $inv->sum('amount_paid');
            $pay[$b->id] = ['paid' => round($paid, 2), 'total' => $total, 'state' => $paid <= 0 ? 'unpaid' : ($paid + 0.5 >= $total ? 'paid' : 'partial')];
        }
        $rows = [];
        $count = ['free' => 0, 'blocked' => 0, 'option' => 0, 'reserved' => 0, 'partial' => 0, 'paid' => 0];
        foreach (Space::where('event_id', $e->id)->orderBy('code')->get() as $s) {
            $b = $byspace[$s->id] ?? null;
            $state = match (true) {
                $s->blocked => 'blocked',
                ! $b => 'free',
                $b->status === 'option' => 'option',
                ($pay[$b->id]['state'] ?? '') === 'paid' => 'paid',
                ($pay[$b->id]['state'] ?? '') === 'partial' => 'partial',
                default => 'reserved',
            };
            $count[$state]++;
            $rows[] = ['id' => $s->id, 'code' => $s->code, 'category' => $s->category, 'zone' => $s->zone, 'area' => $s->area, 'width_m' => $s->width_m, 'depth_m' => $s->depth_m,
                'price' => $s->price, 'x' => $s->x, 'y' => $s->y, 'w' => $s->w, 'h' => $s->h, 'hall_id' => $s->hall_id, 'rotation' => (int) $s->rotation, 'state' => $state,
                'booking_id' => $b?->id, 'exhibitor' => $b?->exhibitor_name, 'option_until' => $b?->option_until?->toDateString(),
                'paid' => $b ? ($pay[$b->id]['paid'] ?? 0) : null, 'total' => $b ? ($pay[$b->id]['total'] ?? 0) : null];
        }

        return ['spaces' => $rows, 'counts' => $count, 'cols' => $e->plan_cols, 'rows' => $e->plan_rows, 'currency' => $this->currency($e)];
    }

    /** Règlement reçu hors ligne (espèces, virement, Mobile Money) : solde des factures de la réservation. */
    public function markPaid(Booking $b, string $method, ?string $reference = null): float
    {
        if ($b->status !== 'confirmed') {
            throw new \DomainException('Confirmez d\'abord la réservation : ses factures sont alors émises.');
        }
        $e = $b->event ?? Event::find($b->event_id);
        if (! $b->balance_invoice_id && $b->deposit_invoice_id) {
            $this->invoiceBalance($b->fresh());
            $b = $b->fresh();
        }
        $done = 0.0;
        foreach ($b->invoices() as $i) {
            if ($i['status'] !== 'validated' || $i['total'] - $i['amount_paid'] < 0.01) {
                continue;
            }
            $amount = round($i['total'] - $i['amount_paid'], 2);
            $r = app(\App\Services\EntityWriter::class)->upsert(\App\Modules\Ventes\Models\SalesPayment::class, (string) \Illuminate\Support\Str::uuid(), [
                'document_id' => $i['id'], 'date' => now()->toDateString(), 'amount' => $amount, 'method' => $method, 'reference' => $reference ?: 'Stand '.$this->spaceCodes($b),
            ]);
            if ($r['status'] !== \App\Services\EntityWriter::APPLIED) {
                throw new \DomainException($r['message'] ?? 'Encaissement refusé.');
            }
            $done += $amount;
        }
        if ($done <= 0) {
            throw new \DomainException('Rien à encaisser : la réservation est déjà soldée.');
        }

        return round($done, 2);
    }

    // ------------------------------------------------------------------ espace exposant / sponsor

    public const PROFILE_FIELDS = ['tagline', 'description', 'website', 'email', 'phone', 'whatsapp', 'address', 'facebook', 'instagram', 'linkedin', 'tiktok', 'youtube', 'products', 'offer', 'sector'];

    public function saveProfile(Booking $b, array $d, ?\Illuminate\Http\UploadedFile $logo = null, ?bool $publish = null): Booking
    {
        $p = (array) ($b->profile ?? []);
        foreach (self::PROFILE_FIELDS as $k) {
            if (array_key_exists($k, $d)) {
                $v = trim((string) $d[$k]);
                $p[$k] = $v === '' ? null : \Illuminate\Support\Str::limit($v, in_array($k, ['description', 'products'], true) ? 4000 : 300, '');
            }
        }
        foreach (['website', 'facebook', 'instagram', 'linkedin', 'tiktok', 'youtube'] as $k) {
            if (! empty($p[$k]) && ! preg_match('#^https?://#i', $p[$k])) {
                $p[$k] = 'https://'.ltrim($p[$k], '/');
            }
        }
        $b->forceFill(['profile' => array_filter($p, fn ($v) => $v !== null)]);
        if ($logo) {
            $ext = strtolower($logo->getClientOriginalExtension());
            if (! in_array($ext, ['png', 'jpg', 'jpeg', 'webp'], true) || $logo->getSize() > 2 * 1024 * 1024) {
                throw new \DomainException('Logo : image PNG, JPG ou WEBP de 2 Mo au plus.');
            }
            $path = 'events/'.$b->company_id.'/logos/'.$b->id.'.'.$ext;
            \Illuminate\Support\Facades\Storage::disk('public')->put($path, (string) file_get_contents($logo->getRealPath()));
            $b->forceFill(['logo_path' => $path]);
        }
        if ($publish !== null) {
            $b->forceFill(['profile_published' => $publish]);
        }
        $b->saveQuietly();

        return $b;
    }

    public function logoUrl(Booking $b): ?string
    {
        return $b->logo_path ? \Illuminate\Support\Facades\Storage::disk('public')->url($b->logo_path).'?v='.($b->updated_at?->timestamp ?? 0) : null;
    }

    /** Annuaire public : sponsors par formule, puis exposants (fiches publiées des réservations confirmées). */
    public function directory(Event $e): array
    {
        $packages = Package::where('event_id', $e->id)->get()->keyBy('id');
        $out = ['sponsors' => [], 'exhibitors' => []];
        foreach (Booking::where('event_id', $e->id)->where('status', 'confirmed')->where('profile_published', true)->orderBy('exhibitor_name')->get() as $b) {
            $sponsor = collect($b->items ?? [])->map(fn ($i) => $packages[$i['package_id'] ?? ''] ?? null)->filter(fn ($p) => $p && $p->kind === 'sponsor')->sortByDesc('price')->first();
            $row = ['booking' => $b, 'profile' => (array) $b->profile, 'logo' => $this->logoUrl($b), 'stands' => $this->spaceCodes($b), 'tier' => $sponsor?->name, 'tier_price' => (float) ($sponsor?->price ?? 0)];
            $sponsor ? $out['sponsors'][] = $row : $out['exhibitors'][] = $row;
        }
        usort($out['sponsors'], fn ($a, $b) => $b['tier_price'] <=> $a['tier_price']);

        return $out;
    }


    // ------------------------------------------------------------------ avantages des formules

    /** Avantages de la réservation (formules et options), avec ceux déjà livrés. */
    public function benefits(Booking $b): array
    {
        $ids = collect($b->items ?? [])->pluck('package_id')->filter()->unique()->values()->all();
        if (! $ids) {
            return [];
        }
        $done = (array) ($b->benefits_done ?? []);
        $out = [];
        foreach (Package::withoutGlobalScopes()->where('company_id', $b->company_id)->whereIn('id', $ids)->orderBy('sort')->get() as $p) {
            foreach ((array) ($p->benefits ?? []) as $text) {
                $key = substr(md5($p->id.'|'.$text), 0, 12);
                $d = $done[$key] ?? null;
                $out[] = ['key' => $key, 'package' => $p->name, 'text' => $text, 'done' => (bool) $d, 'done_at' => $d['at'] ?? null, 'done_by' => $d['by'] ?? null];
            }
        }

        return $out;
    }

    public function setBenefit(Booking $b, string $key, bool $done): Booking
    {
        $item = collect($this->benefits($b))->firstWhere('key', $key);
        if (! $item) {
            throw new \DomainException('Avantage introuvable pour cette réservation.');
        }
        $all = (array) ($b->benefits_done ?? []);
        if ($done) {
            $all[$key] = ['at' => now()->toIso8601String(), 'by' => auth()->user()?->name];
        } else {
            unset($all[$key]);
        }
        $b->forceFill(['benefits_done' => $all ?: null])->save();
        $this->shareActivity($b, $done ? 'a livré l\'avantage' : 'a remis à faire l\'avantage', '« '.$item['text'].' » ('.$item['package'].')', 'benefit');

        return $b->fresh();
    }

    // ------------------------------------------------------------------ fil d'activité et notifications

    public function log(Booking|Event $target, string $type, ?string $body = null, ?string $actor = null, ?int $userId = null): void
    {
        $isBooking = $target instanceof Booking;
        \Illuminate\Support\Facades\DB::table('ev_activity')->insert([
            'company_id' => $target->company_id, 'event_id' => $isBooking ? $target->event_id : $target->id, 'booking_id' => $isBooking ? $target->id : null,
            'user_id' => $userId ?? auth()->id(), 'actor' => mb_substr((string) ($actor ?? auth()->user()?->name), 0, 160) ?: null, 'type' => $type,
            'body' => $body !== null ? mb_substr($body, 0, 5000) : null, 'created_at' => now(),
        ]);
    }

    public static function listLabel(?string $category): string
    {
        return ['exposant' => 'l\'exposant', 'sponsor' => 'le sponsor', 'partenaire' => 'le partenaire', 'client' => 'le client'][$category ?: 'exposant'] ?? 'l\'exposant';
    }

    /**
     * Une personne agit sur une fiche partagée : inscrit au fil d'activité et prévient tous ceux qui voient la fiche.
     * Ex. : « Awa a modifié l'exposant SOTRA : emplacements, remise ».
     */
    public function shareActivity(Booking $b, string $verb, ?string $detail = null, string $type = 'update', ?string $actor = null): void
    {
        $actor ??= auth()->user()?->name ?? 'Quelqu\'un';
        $name = $b->exhibitor_name ?: $b->partner_name ?: $b->number;
        $title = $actor.' '.$verb.' '.self::listLabel($b->category).' '.$name;
        $this->log($b, $type, trim($verb.($detail ? ' : '.$detail : '')), $actor);
        $e = Event::withoutGlobalScopes()->find($b->event_id);
        AppNotification::send($b->company_id, EventAccess::audience($b, $e), 'event_activity', $title, trim(($detail ? $detail.' · ' : '').($e?->name ?? '')), 'evenements', $b->id, auth()->id());
    }

    /** Fil d'activité d'une réservation, ou de tout l'événement (fiches visibles par l'utilisateur). */
    public function activity(Event $e, ?Booking $b, \App\Models\User $u, int $limit = 200): array
    {
        $q = \Illuminate\Support\Facades\DB::table('ev_activity')->where('company_id', $e->company_id)->where('event_id', $e->id)->orderByDesc('id')->limit($limit);
        if ($b) {
            $q->where('booking_id', $b->id);
        } else {
            $lists = EventAccess::lists($e, $u);
            if ($lists !== null) {
                $q->where(fn ($w) => $w->whereNull('booking_id')->orWhereIn('booking_id', Booking::where('event_id', $e->id)->whereIn('category', $lists ?: ['-'])->select('id')));
            }
        }
        $names = Booking::where('event_id', $e->id)->get(['id', 'exhibitor_name', 'partner_name', 'number'])->keyBy('id');

        return $q->get()->map(fn ($r) => ['id' => $r->id, 'booking_id' => $r->booking_id, 'type' => $r->type, 'actor' => $r->actor, 'user_id' => $r->user_id, 'body' => $r->body,
            'at' => \Illuminate\Support\Carbon::parse($r->created_at)->toIso8601String(),
            'target' => $r->booking_id ? ($names[$r->booking_id]->exhibitor_name ?? $names[$r->booking_id]->partner_name ?? $names[$r->booking_id]->number ?? null) : null])->all();
    }

    /** Fiche client modifiée : les équipes des événements en cours où il expose sont prévenues. */
    public function partnerChanged(\App\Modules\Core\Models\Partner $p, array $fields): void
    {
        $events = Event::where('end_date', '>=', now()->subDays(30)->toDateString())->whereNotIn('status', ['cancelled'])->pluck('id');
        foreach (Booking::whereIn('event_id', $events)->where('partner_id', $p->id)->whereIn('status', Booking::ACTIVE)->get() as $b) {
            $this->shareActivity($b, 'a mis à jour la fiche client de', implode(', ', $fields), 'partner');
        }
    }

    // ------------------------------------------------------------------ espace exposant : accès

    public function spaceUrl(Booking $b): ?string
    {
        $e = Event::withoutGlobalScopes()->find($b->event_id);

        return $e?->public_token && $b->public_token ? url('/salon/'.$e->public_token.'/r/'.$b->public_token.'/espace') : null;
    }

    /** Active (et envoie les accès) ou suspend l'espace de l'exposant. */
    public function setSpaceAccess(Booking $b, bool $enabled, array $channels = []): array
    {
        if ($enabled && ! in_array($b->status, Booking::ACTIVE, true)) {
            throw new \DomainException('Seule une réservation en cours (option ou confirmée) peut avoir un espace exposant.');
        }
        $changed = (bool) $b->space_enabled !== $enabled;
        $b->forceFill(['space_enabled' => $enabled])->save();
        if ($changed) {
            $this->shareActivity($b, $enabled ? 'a activé l\'espace exposant de' : 'a suspendu l\'espace exposant de', null, $enabled ? 'access_on' : 'access_off');
        }
        $sent = [];
        if ($enabled && $channels) {
            $sent = $this->sendSpaceAccess($b, $channels);
        }

        return ['booking' => $b->fresh(), 'sent' => $sent, 'url' => $this->spaceUrl($b)];
    }

    public function sendSpaceAccess(Booking $b, array $channels): array
    {
        $company = app('tenant');
        $e = Event::find($b->event_id);
        $url = $this->spaceUrl($b);
        $login = url('/exposant');
        $messaging = app(\App\Messaging\MessagingService::class);
        $available = $messaging->available($company);
        $name = $b->contact_name ?: $b->exhibitor_name;
        $text = "Bonjour $name, {$company->name} vous ouvre votre espace exposant pour « {$e->name} » : montant réglé, avantages de votre formule, fiche de votre entreprise et logo, programme et assistance.\n$url\n\nLien perdu ? Recevez-le à nouveau sur $login avec votre e-mail ou votre téléphone.";
        $sent = [];
        foreach (array_unique($channels) as $ch) {
            $to = $ch === 'email' ? $b->contact_email : $b->contact_phone;
            if (! $to || empty($available[$ch])) {
                continue;
            }
            $msg = $ch === 'email'
                ? new \App\Messaging\Message(to: $to, toName: $name, subject: 'Votre espace exposant — '.$e->name, html: $this->spaceEmailHtml($company, $e, $b, $url, $login), text: $text, replyTo: $company->email)
                : new \App\Messaging\Message(to: $to, toName: $name, text: $text);
            try {
                $messaging->send($company, $ch, $msg, 'ev-space:'.$b->id);
                $sent[] = $ch;
            } catch (\Throwable $ex) {
                report($ex);
            }
        }
        if ($sent) {
            $b->forceFill(['space_invited_at' => now(), 'space_invited_via' => implode(',', $sent)])->save();
            $this->log($b, 'invite', 'Accès envoyés par '.implode(' et ', array_map(fn ($c) => ['email' => 'e-mail', 'whatsapp' => 'WhatsApp', 'sms' => 'SMS'][$c] ?? $c, $sent)));
        }

        return $sent;
    }

    protected function spaceEmailHtml(Company $company, Event $e, Booking $b, string $url, string $login): string
    {
        $n = e($b->contact_name ?: $b->exhibitor_name);
        $ev = e($e->name);
        $co = e($company->name);
        $dates = e($e->start_date->format('d/m/Y').($e->end_date->ne($e->start_date) ? ' au '.$e->end_date->format('d/m/Y') : '').($e->venue ? ' · '.$e->venue : ''));
        $u = e($url);
        $l = e($login);

        return <<<HTML
<div style="font-family:Arial,sans-serif;max-width:540px;margin:auto;color:#0B1B3A">
  <h2 style="margin:0 0 6px">Bonjour $n,</h2>
  <p style="color:#5B6B85;margin:0 0 14px">$ev — $dates</p>
  <p style="line-height:1.5">$co vous ouvre votre <b>espace exposant</b>. Vous y retrouvez le montant réglé, les avantages de votre formule, la fiche de votre entreprise à compléter (logo, présentation, contacts), le programme de l'événement et l'assistance.</p>
  <p style="margin:24px 0"><a href="$u" style="background:#1F6FEB;color:#fff;padding:14px 22px;border-radius:10px;text-decoration:none;font-weight:bold">Ouvrir mon espace exposant</a></p>
  <p style="color:#5B6B85;font-size:13px">Aucun mot de passe : ce lien vous est personnel, ne le transférez pas. Lien perdu ? Recevez-le à nouveau sur <a href="$l">$l</a> avec votre e-mail ou votre téléphone.</p>
  <p style="color:#5B6B85;font-size:13px">$co</p>
</div>
HTML;
    }

    /** Une « connexion » de l'exposant à son espace par tranche de 30 minutes. */
    public function touchSpaceLogin(Booking $b): void
    {
        if (! $b->space_last_login_at || $b->space_last_login_at->lt(now()->subMinutes(30))) {
            $b->forceFill(['space_last_login_at' => now(), 'space_login_count' => (int) $b->space_login_count + 1])->saveQuietly();
            $b->logSyncChange('upsert');
            $this->log($b, 'login', null, $b->contact_name ?: $b->exhibitor_name, 0);
        }
    }

    // ------------------------------------------------------------------ espace exposant : support

    public function messages(Booking $b): array
    {
        return \Illuminate\Support\Facades\DB::table('ev_activity')->where('booking_id', $b->id)->whereIn('type', ['message', 'reply'])->orderBy('id')->get()
            ->map(fn ($r) => ['id' => $r->id, 'from' => $r->type === 'message' ? 'exhibitor' : 'team', 'actor' => $r->actor, 'body' => $r->body,
                'at' => \Illuminate\Support\Carbon::parse($r->created_at)->toIso8601String()])->all();
    }

    /** Message de l'exposant depuis son espace : l'équipe qui suit la fiche est prévenue. */
    public function exhibitorMessage(Booking $b, string $body): void
    {
        $actor = $b->contact_name ?: $b->exhibitor_name;
        $this->log($b, 'message', $body, $actor, 0);
        $b->forceFill(['unread_messages' => (int) $b->unread_messages + 1])->save();
        $e = Event::find($b->event_id);
        AppNotification::send($b->company_id, EventAccess::audience($b, $e), 'event_support', 'Message de '.($b->exhibitor_name ?: $actor).' (espace exposant)',
            \Illuminate\Support\Str::limit($body, 160).' · '.($e?->name ?? ''), 'evenements', $b->id);
    }

    /** Réponse de l'équipe : visible dans l'espace et envoyée par e-mail / WhatsApp si possible. */
    public function teamReply(Booking $b, string $body): void
    {
        $this->log($b, 'reply', $body);
        $b->forceFill(['unread_messages' => 0])->save();
        $e = Event::find($b->event_id);
        AppNotification::send($b->company_id, EventAccess::audience($b, $e), 'event_activity', (auth()->user()?->name ?? 'L\'équipe').' a répondu à '.self::listLabel($b->category).' '.($b->exhibitor_name ?: $b->partner_name),
            \Illuminate\Support\Str::limit($body, 140).' · '.$e->name, 'evenements', $b->id, auth()->id());
        $company = app('tenant');
        $url = $this->spaceUrl($b);
        $messaging = app(\App\Messaging\MessagingService::class);
        $available = $messaging->available($company);
        $text = 'Réponse de '.$company->name.' ('.$e->name.") :\n\n".$body."\n\nVotre espace : ".$url;
        foreach (['email' => $b->contact_email, 'whatsapp' => $b->contact_phone] as $ch => $to) {
            if ($to && ! empty($available[$ch]) && $b->space_enabled) {
                rescue(fn () => $messaging->send($company, $ch, $ch === 'email'
                    ? new \App\Messaging\Message(to: $to, subject: 'Réponse à votre message — '.$e->name, html: nl2br(e($text)), text: $text, replyTo: $company->email)
                    : new \App\Messaging\Message(to: $to, text: $text), 'ev-space:'.$b->id), null, false);
                break;
            }
        }
    }

    /** Lien perdu : renvoie le lien des espaces actifs liés à cet e-mail ou ce numéro (réponse identique dans tous les cas). */
    public function resendLinks(string $contact): void
    {
        $isEmail = str_contains($contact, '@');
        $digits = preg_replace('/\D/', '', $contact);
        if (! $isEmail && strlen($digits) < 8) {
            return;
        }
        $q = Booking::withoutGlobalScopes()->where('space_enabled', true)->whereIn('status', Booking::ACTIVE)->whereNull('deleted_at');
        $isEmail ? $q->whereRaw('lower(contact_email) = ?', [mb_strtolower($contact)]) : $q->where('contact_phone', 'like', '%'.implode('%', str_split(substr($digits, -6))));
        foreach ($q->limit(30)->get() as $b) {
            if (! $isEmail && substr(preg_replace('/\D/', '', (string) $b->contact_phone), -8) !== substr($digits, -8)) {
                continue;
            }
            $c = Company::find($b->company_id);
            if (! $c || ! $c->hasModule('evenements')) {
                continue;
            }
            app()->instance('tenant', $c);
            $b = Booking::find($b->id);
            $ev = Event::find($b->event_id);
            if (! $ev || in_array($ev->status, ['done', 'cancelled'], true) && $ev->end_date->lt(now()->subDays(60))) {
                continue;
            }
            $this->sendSpaceAccess($b, [$isEmail ? 'email' : 'whatsapp']);
        }
    }

    // ------------------------------------------------------------------ programme

    public function savePdf(Event $e, ?\Illuminate\Http\UploadedFile $f): Event
    {
        if ($f) {
            if (strtolower($f->getClientOriginalExtension()) !== 'pdf' || $f->getSize() > 15 * 1024 * 1024) {
                throw new \DomainException('Programme : fichier PDF de 15 Mo au plus.');
            }
            $path = 'events/'.$e->company_id.'/programme-'.$e->id.'.pdf';
            \Illuminate\Support\Facades\Storage::disk('local')->put($path, (string) file_get_contents($f->getRealPath()));
            $e->forceFill(['program_pdf_path' => $path, 'program_pdf_name' => mb_substr($f->getClientOriginalName(), 0, 250)])->save();
        } else {
            if ($e->program_pdf_path) {
                \Illuminate\Support\Facades\Storage::disk('local')->delete($e->program_pdf_path);
            }
            $e->forceFill(['program_pdf_path' => null, 'program_pdf_name' => null])->save();
        }
        $this->log($e, 'program', $f ? 'Programme PDF déposé' : 'Programme PDF retiré');

        return $e->fresh();
    }

    public function program(Event $e): array
    {
        return \App\Modules\Evenements\Models\ProgramItem::where('event_id', $e->id)->orderBy('day')->orderByRaw('coalesce(start_time, \'99:99\')')->orderBy('sort')->get()
            ->groupBy(fn ($i) => $i->day->toDateString())->all();
    }


    // ------------------------------------------------------------------ plans de masse

    /** Taille (m) du plan : l'événement pour le plan principal, sinon l'espace (hall) choisi. */
    public function planSize(string $eventId, ?string $hallId): array
    {
        if ($hallId) {
            $h = \App\Modules\Evenements\Models\Hall::where('event_id', $eventId)->find($hallId);
            if (! $h) {
                throw new \DomainException('Cet espace n\'appartient pas à l\'événement.');
            }

            return [(int) $h->width, (int) $h->height];
        }
        $e = Event::find($eventId);

        return [(int) ($e?->plan_cols ?? 24), (int) ($e?->plan_rows ?? 14)];
    }

    public function planBgUrl(?string $path, $updatedAt = null): ?string
    {
        return $path ? \Illuminate\Support\Facades\Storage::disk('public')->url($path).'?v='.($updatedAt?->timestamp ?? 0) : null;
    }

    /** Plan réel en fond (image ; un PDF est converti en image par l'application avant l'envoi). */
    public function savePlanBackground(Event $e, ?string $hallId, ?\Illuminate\Http\UploadedFile $f): Event|\App\Modules\Evenements\Models\Hall
    {
        $target = $hallId ? \App\Modules\Evenements\Models\Hall::where('event_id', $e->id)->findOrFail($hallId) : $e;
        $col = $hallId ? 'bg_path' : 'plan_bg_path';
        $disk = \Illuminate\Support\Facades\Storage::disk('public');
        if ($target->{$col}) {
            $disk->delete($target->{$col});
        }
        $path = null;
        if ($f) {
            $ext = strtolower($f->getClientOriginalExtension());
            if (! in_array($ext, ['png', 'jpg', 'jpeg', 'webp'], true) || $f->getSize() > 15 * 1024 * 1024) {
                throw new \DomainException('Plan : image PNG, JPG ou WEBP de 15 Mo au plus.');
            }
            $path = 'events/'.$e->company_id.'/plans/'.($hallId ?: $e->id).'-'.\Illuminate\Support\Str::random(6).'.'.$ext;
            $disk->put($path, (string) file_get_contents($f->getRealPath()));
        }
        $target->forceFill([$col => $path])->save();

        return $target->fresh();
    }

    /** Espaces du plan (principal + halls) avec stands, éléments et état de chaque stand. */
    public function floorPlan(Event $e, bool $public = false): array
    {
        $state = collect($this->planState($e)['spaces'])->keyBy('id');
        $published = $public ? Booking::where('event_id', $e->id)->where('status', 'confirmed')->get()->keyBy('id') : collect();
        $halls = [['id' => null, 'name' => $e->plan_name ?: 'Plan principal', 'width' => (int) $e->plan_cols, 'height' => (int) $e->plan_rows, 'grid' => (float) ($e->plan_grid ?: 1),
            'bg_url' => $this->planBgUrl($e->plan_bg_path, $e->updated_at)]];
        foreach (\App\Modules\Evenements\Models\Hall::where('event_id', $e->id)->orderBy('sort')->orderBy('name')->get() as $h) {
            $halls[] = ['id' => $h->id, 'name' => $h->name, 'width' => (int) $h->width, 'height' => (int) $h->height, 'grid' => (float) $h->grid, 'bg_url' => $this->planBgUrl($h->bg_path, $h->updated_at)];
        }
        $cats = collect($e->categories ?? [])->keyBy('name');
        $spaces = Space::where('event_id', $e->id)->orderBy('code')->get();
        $items = \App\Modules\Evenements\Models\PlanItem::where('event_id', $e->id)->orderBy('sort')->get();
        foreach ($halls as &$h) {
            $h['spaces'] = $spaces->filter(fn ($s) => $s->hall_id === $h['id'])->map(function ($s) use ($state, $cats, $public, $published) {
                $st = $state[$s->id] ?? [];
                $b = $public && ($st['booking_id'] ?? null) ? $published->get($st['booking_id']) : null;

                return ['id' => $s->id, 'code' => $s->code, 'category' => $s->category, 'color' => $cats[$s->category]['color'] ?? null, 'zone' => $s->zone,
                    'x' => (float) $s->x, 'y' => (float) $s->y, 'w' => (float) $s->w, 'h' => (float) $s->h, 'rotation' => (int) $s->rotation, 'area' => $s->area,
                    'state' => $st['state'] ?? 'free',
                    'exhibitor' => $public ? ($b && $b->profile_published ? $b->exhibitor_name : null) : ($st['exhibitor'] ?? null),
                    'logo' => $public && $b && $b->profile_published ? $this->logoUrl($b) : null,
                    'tagline' => $public && $b && $b->profile_published ? (((array) $b->profile)['tagline'] ?? null) : null];
            })->values()->all();
            $h['items'] = $items->filter(fn ($i) => $i->hall_id === $h['id'])->map(fn ($i) => ['id' => $i->id, 'kind' => $i->kind, 'label' => $i->label ?: (\App\Modules\Evenements\Models\PlanItem::KINDS[$i->kind] ?? ''),
                'x' => (float) $i->x, 'y' => (float) $i->y, 'w' => (float) $i->w, 'h' => (float) $i->h, 'rotation' => (int) $i->rotation, 'color' => $i->color])->values()->all();
        }
        unset($h);

        return ['halls' => array_values(array_filter($halls, fn ($h) => $h['id'] !== null || $h['spaces'] || $h['items'] || $h['bg_url'] || count($halls) === 1)), 'categories' => array_values($e->categories ?? [])];
    }

    // ------------------------------------------------------------------ page publique

    public function findOrCreatePartner(array $c): Partner
    {
        $digits = preg_replace('/\D/', '', (string) ($c['phone'] ?? ''));
        $p = null;
        if (! empty($c['email'])) {
            $p = Partner::whereRaw('lower(email) = ?', [mb_strtolower($c['email'])])->first();
        }
        if (! $p && strlen($digits) >= 8) {
            $p = Partner::where('phone', 'like', '%'.implode('%', str_split(substr($digits, -6))))->get()
                ->first(fn ($x) => substr(preg_replace('/\D/', '', (string) $x->phone), -8) === substr($digits, -8));
        }

        return $p ?? Partner::create(['name' => $c['company'], 'type' => 'customer', 'phone' => $c['phone'] ?? null, 'email' => $c['email'] ?? null,
            'notes' => 'Créé par une demande de stand en ligne']);
    }

    /** Demande d'un exposant depuis la page publique : option sur les emplacements choisis. */
    public function publicRequest(Event $e, array $d): Booking
    {
        if ($e->status !== 'open' || ! $e->public_enabled) {
            throw new \DomainException('Les réservations en ligne sont fermées pour cet événement.');
        }
        $partner = $this->findOrCreatePartner($d);
        $items = [];
        foreach ($d['packages'] ?? [] as $pid => $q) {
            if ((int) $q > 0) {
                $p = Package::where('event_id', $e->id)->where('active', true)->where('online', true)->find($pid);
                if ($p) {
                    $items[] = ['package_id' => $p->id, 'quantity' => min(50, (int) $q)];
                }
            }
        }
        $id = (string) Str::uuid();
        Booking::$systemWrite = true;
        try {
            $res = app(EntityWriter::class)->upsert(Booking::class, $id, [
                'event_id' => $e->id, 'partner_id' => $partner->id, 'status' => 'option', 'space_ids' => array_values($d['spaces'] ?? []), 'items' => $items,
                'exhibitor_name' => $d['company'], 'contact_name' => $d['name'], 'contact_phone' => $d['phone'], 'contact_email' => $d['email'] ?? null,
                'notes' => trim('Demande en ligne. '.($d['message'] ?? '')),
            ]);
        } finally {
            Booking::$systemWrite = false;
        }
        if ($res['status'] !== EntityWriter::APPLIED) {
            throw new \DomainException($res['message'] === 'Données invalides.' ? 'Vérifiez votre demande.' : $res['message']);
        }
        $b = Booking::find($id);
        $b->forceFill(['source' => 'online'])->saveQuietly();
        if ($e->online_deposit && $b->amounts($e)['total_ht'] > 0) {
            $this->invoiceOnConfirm($b); // acompte payable en ligne tout de suite ; confirmation au paiement
        }
        $this->notifyStaff($b, 'Nouvelle demande de stand en ligne', false);

        return $b->fresh();
    }
}
