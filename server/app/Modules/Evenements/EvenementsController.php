<?php

namespace App\Modules\Evenements;

use App\Http\Controllers\Controller;
use App\Modules\Evenements\Models\Booking;
use App\Modules\Evenements\Models\Event;
use App\Modules\Evenements\Models\Space;
use App\Services\EntityWriter;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Str;

class EvenementsController extends Controller
{
    public function __construct(private EventService $svc) {}

    private function guard(callable $fn)
    {
        try {
            return $fn();
        } catch (\DomainException $e) {
            return response()->json(['message' => $e->getMessage()], 422);
        }
    }

    /** Responsable des événements, ou chef de projet (et adjoints) de l'événement. */
    private function leadOf(?string $eventId): void
    {
        $u = auth()->user();
        if ($u->hasPermission('evenements.manage')) {
            return;
        }
        $e = Event::find($eventId);
        abort_unless($e && EventAccess::isLead($e, $u), 403, 'Réservé au chef de projet et aux responsables des événements.');
    }

    /** Réservation visible / modifiable par l'utilisateur (événements réservés à l'équipe). */
    private function booking(string $id, bool $edit = false): Booking
    {
        $b = Booking::findOrFail($id);
        $u = auth()->user();
        abort_unless(EventAccess::canSee($b, $u), 404);
        if ($edit && ! EventAccess::canEdit($b, $u)) {
            abort(response()->json(['message' => 'Vous ne pouvez pas modifier cette fiche : demandez au responsable de l\'événement de vous l\'attribuer.'], 403));
        }

        return $b;
    }

    public function activity(string $id)
    {
        $e = Event::findOrFail($id);

        return ['data' => $this->svc->activity($e, null, auth()->user())];
    }

    public function bookingActivity(string $id)
    {
        $b = $this->booking($id);

        return ['data' => ['activity' => $this->svc->activity(Event::findOrFail($b->event_id), $b, auth()->user(), 300), 'messages' => $this->svc->messages($b),
            'space_url' => $this->svc->spaceUrl($b), 'benefits' => $this->svc->benefits($b)]];
    }

    public function spaceAccess(Request $r, string $id)
    {
        $v = $r->validate(['enabled' => 'required|boolean', 'channels' => 'nullable|array', 'channels.*' => 'in:email,whatsapp,sms']);
        $b = $this->booking($id, true);

        return $this->guard(function () use ($b, $v) {
            $res = $this->svc->setSpaceAccess($b, (bool) $v['enabled'], $v['channels'] ?? []);

            return ['data' => $res['booking']->toSyncArray(), 'sent' => $res['sent'], 'url' => $res['url']];
        });
    }

    public function spaceSend(Request $r, string $id)
    {
        $v = $r->validate(['channels' => 'required|array|min:1', 'channels.*' => 'in:email,whatsapp,sms']);
        $b = $this->booking($id, true);
        if (! $b->space_enabled) {
            return response()->json(['message' => 'Activez d\'abord l\'espace exposant.'], 422);
        }
        $sent = $this->svc->sendSpaceAccess($b, $v['channels']);
        if (! $sent) {
            return response()->json(['message' => 'Aucun envoi possible : vérifiez l\'e-mail ou le téléphone du contact et les canaux configurés (e-mail, WhatsApp).'], 422);
        }

        return ['data' => $b->fresh()->toSyncArray(), 'sent' => $sent];
    }

    public function reply(Request $r, string $id)
    {
        $v = $r->validate(['body' => 'required|string|max:5000']);
        $b = $this->booking($id, true);
        $this->svc->teamReply($b, trim($v['body']));

        return ['data' => $b->fresh()->toSyncArray(), 'messages' => $this->svc->messages($b)];
    }

    public function markRead(string $id)
    {
        $b = $this->booking($id);
        if ($b->unread_messages) {
            $b->forceFill(['unread_messages' => 0])->save();
        }

        return ['data' => $b->fresh()->toSyncArray()];
    }

    public function benefit(Request $r, string $id)
    {
        $v = $r->validate(['key' => 'required|string|max:20', 'done' => 'required|boolean']);
        $b = $this->booking($id, true);

        return $this->guard(fn () => ['data' => $this->svc->setBenefit($b, $v['key'], (bool) $v['done'])->toSyncArray()]);
    }

    public function programPdf(Request $r, string $id)
    {
        $e = Event::findOrFail($id);
        if (! EventAccess::canProgram($e, auth()->user())) {
            return response()->json(['message' => 'Seuls le créateur de l\'événement, le responsable et les personnes désignées modifient le programme.'], 403);
        }
        $r->validate(['file' => 'nullable|file|max:15360']);

        return $this->guard(fn () => ['data' => $this->svc->savePdf($e, $r->file('file'))->toSyncArray()]);
    }

    /** Personnes de la société qui peuvent faire partie de l'équipe (droits Événements). */
    public function teamUsers()
    {
        return ['data' => \App\Models\User::where('company_id', app('tenant')->id)->where('is_active', true)->orderBy('name')->get()
            ->filter(fn ($u) => $u->hasPermission(Booking::$viewPermission))
            ->map(fn ($u) => ['id' => $u->id, 'name' => $u->name, 'email' => $u->email, 'lead' => $u->hasPermission('evenements.manage'),
                'can_edit' => $u->hasPermission(Booking::$managePermission)])->values()];
    }

    public function stats(string $id)
    {
        return ['data' => $this->svc->stats(Event::findOrFail($id))];
    }

    public function invoiceBalance(string $id)
    {
        $this->leadOf(Booking::findOrFail($id)->event_id);
        $this->booking($id, true);

        return $this->guard(fn () => ['data' => $this->svc->invoiceBalance(Booking::findOrFail($id))->fresh('lines')->toSyncArray(), 'booking' => Booking::find($id)->toSyncArray()]);
    }

    public function checkin(Request $r, string $id)
    {
        $b = $this->booking($id, true);
        if ($b->status !== 'confirmed') {
            return response()->json(['message' => 'Seul un exposant confirmé peut être accueilli.'], 422);
        }
        $b->checked_in_at = $r->boolean('undo') ? null : now();
        $b->save();

        return ['data' => $b->toSyncArray()];
    }

    /** Génère une rangée d'emplacements (A01…A10) sur le plan. */
    public function generateSpaces(Request $r, string $id)
    {
        $event = Event::findOrFail($id);
        $this->leadOf($event->id);
        $v = $r->validate([
            'prefix' => 'required|string|max:8', 'start' => 'integer|min:0|max:999', 'count' => 'required|integer|min:1|max:80',
            'x' => 'required|numeric|min:0|max:2000', 'y' => 'required|numeric|min:0|max:2000', 'w' => 'numeric|min:0.5|max:200', 'h' => 'numeric|min:0.5|max:200',
            'direction' => 'in:horizontal,vertical', 'gap' => 'numeric|min:0|max:50', 'hall_id' => 'nullable|uuid', 'category' => 'nullable|string|max:80', 'zone' => 'nullable|string|max:80',
            'price' => 'nullable|numeric|min:0', 'area' => 'nullable|numeric|min:0',
        ]);
        $w = $v['w'] ?? 2;
        $h = $v['h'] ?? 2;
        $gap = $v['gap'] ?? 0;
        $start = $v['start'] ?? 1;
        $digits = max(2, strlen((string) ($start + $v['count'] - 1)));

        return $this->guard(function () use ($v, $event, $w, $h, $gap, $start, $digits) {
            $ids = DB::transaction(function () use ($v, $event, $w, $h, $gap, $start, $digits) {
                $ids = [];
                for ($i = 0; $i < $v['count']; $i++) {
                    $horizontal = ($v['direction'] ?? 'horizontal') === 'horizontal';
                    $data = array_filter([
                        'event_id' => $event->id, 'code' => $v['prefix'].str_pad((string) ($start + $i), $digits, '0', STR_PAD_LEFT),
                        'x' => $v['x'] + ($horizontal ? $i * ($w + $gap) : 0), 'y' => $v['y'] + ($horizontal ? 0 : $i * ($h + $gap)), 'w' => $w, 'h' => $h,
                        'category' => $v['category'] ?? null, 'zone' => $v['zone'] ?? null, 'price' => $v['price'] ?? null, 'area' => $v['area'] ?? null, 'hall_id' => $v['hall_id'] ?? null,
                    ], fn ($x) => $x !== null);
                    $res = app(EntityWriter::class)->upsert(Space::class, $id = (string) Str::uuid(), $data);
                    if ($res['status'] !== EntityWriter::APPLIED) {
                        throw new \DomainException($res['message'] === 'Données invalides.' ? 'Rangée invalide : '.collect($res['errors'])->flatten()->first() : $res['message']);
                    }
                    $ids[] = $id;
                }

                return $ids;
            });

            return response()->json(['data' => Space::whereIn('id', $ids)->orderBy('code')->get()->map->toSyncArray()], 201);
        });
    }

    public function run()
    {
        return ['data' => $this->svc->runDaily(app('tenant'))];
    }

    /** Plan de masse complet (espaces, stands avec leur état, éléments). */
    public function floorPlan(string $id)
    {
        return ['data' => $this->svc->floorPlan(Event::findOrFail($id))];
    }

    /** Plan réel en fond d'un espace (sans fichier : retire le fond). */
    public function planBackground(Request $r, string $id)
    {
        $this->leadOf($id);
        $r->validate(['file' => 'nullable|file|max:15360', 'hall_id' => 'nullable|uuid']);

        return $this->guard(function () use ($r, $id) {
            $t = $this->svc->savePlanBackground(Event::findOrFail($id), $r->input('hall_id'), $r->file('file'));

            return ['data' => $t->toSyncArray(), 'entity' => $t instanceof Event ? 'ev_events' : 'ev_halls'];
        });
    }

    /** Plan de masse en PDF pour l'impression (A3, A2, A1, A0), un espace par page, légende et liste des exposants. */
    public function planPdf(Request $r, string $id)
    {
        $v = $r->validate(['format' => 'nullable|in:A4,A3,A2,A1,A0', 'hall_id' => 'nullable|uuid', 'names' => 'nullable|boolean']);
        $e = Event::findOrFail($id);
        $pdf = app(FloorPlanPdf::class)->render($e, $this->svc->floorPlan($e), $v['format'] ?? 'A3', $v['hall_id'] ?? null, $r->boolean('names', true));

        return response($pdf, 200, ['Content-Type' => 'application/pdf', 'Content-Disposition' => 'attachment; filename="plan-'.\Illuminate\Support\Str::slug($e->name).'.pdf"']);
    }

    public function plan(string $id)
    {
        return ['data' => $this->svc->planState(Event::findOrFail($id))];
    }

    public function markPaid(Request $r, string $id)
    {
        $v = $r->validate(['method' => 'required|in:cash,mobile_money,bank_transfer,cheque,card,other', 'reference' => 'nullable|string|max:100']);
        $b = $this->booking($id, true);
        $this->leadOf($b->event_id);

        return $this->guard(fn () => ['data' => ['amount' => $this->svc->markPaid($b, $v['method'], $v['reference'] ?? null), 'booking' => $b->fresh()->toSyncArray()]]);
    }

    /** Fiche exposant / sponsor saisie par l'équipe (même contenu que l'espace en ligne de l'exposant). */
    public function profile(Request $r, string $id)
    {
        $b = $this->booking($id, true);
        $this->leadOf($b->event_id);
        $r->validate(['logo' => 'nullable|file|max:2048', 'published' => 'nullable|boolean'] + array_fill_keys(EventService::PROFILE_FIELDS, 'nullable|string|max:4000'));

        return $this->guard(function () use ($b, $r) {
            $saved = $this->svc->saveProfile($b, $r->only(EventService::PROFILE_FIELDS), $r->file('logo'), $r->has('published') ? $r->boolean('published') : null);
            $this->svc->shareActivity($saved, 'a mis à jour la fiche de', $r->file('logo') ? 'logo et présentation' : 'présentation', 'profile');

            return ['data' => $saved->toSyncArray()];
        });
    }
}
