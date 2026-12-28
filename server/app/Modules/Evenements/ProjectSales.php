<?php

namespace App\Modules\Evenements;

use App\Models\AppNotification;
use App\Models\Company;
use App\Models\User;
use App\Modules\Core\Models\ContactProject;
use App\Modules\Evenements\Models\Booking;
use App\Modules\Evenements\Models\Event;
use App\Modules\Evenements\Models\Package;
use App\Modules\Evenements\Models\Space;
use App\Support\ProjectAccess;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\Log;

/**
 * Ce qui reste à vendre sur les événements d'un projet : prévenir les commerciaux ajoutés à l'équipe,
 * et l'équipe quand une offre est presque complète ou complète.
 */
class ProjectSales
{
    public const KIND_LABELS = ['sponsor' => 'sponsor', 'partner' => 'partenaire', 'option' => 'option'];

    /** Offres à places comptées et stands libres des événements en cours du projet. */
    public function remaining(string $projectId): array
    {
        $out = [];
        foreach (Event::where('ct_project_id', $projectId)->whereNotIn('status', ['closed', 'done', 'cancelled'])->orderBy('start_date')->get() as $e) {
            $taken = [];
            foreach (Booking::where('event_id', $e->id)->whereIn('status', Booking::ACTIVE)->get(['space_ids']) as $b) {
                foreach ($b->space_ids ?? [] as $sid) {
                    $taken[$sid] = true;
                }
            }
            $stands = Space::where('event_id', $e->id)->where('blocked', false)->get(['id'])->reject(fn ($s) => isset($taken[$s->id]))->count();
            $offers = [];
            foreach (Package::where('event_id', $e->id)->where('active', true)->whereNotNull('quantity')->where('quantity', '>', 0)->orderBy('sort')->get() as $p) {
                $offers[] = ['name' => $p->name, 'kind' => $p->kind, 'price' => (float) $p->price, 'quantity' => (int) $p->quantity, 'left' => max(0, (int) $p->quantity - $p->sold())];
            }
            $out[] = ['event' => $e->name, 'event_id' => $e->id, 'stands' => $stands, 'offers' => $offers];
        }

        return $out;
    }

    /** « 3 sponsors, 4 partenaires et 12 stands restent à vendre » */
    public function sentence(array $remaining): string
    {
        $n = ['stand' => 0, 'sponsor' => 0, 'partner' => 0, 'option' => 0];
        foreach ($remaining as $ev) {
            $n['stand'] += $ev['stands'];
            foreach ($ev['offers'] as $o) {
                $n[$o['kind']] = ($n[$o['kind']] ?? 0) + $o['left'];
            }
        }
        $parts = [];
        foreach (['sponsor' => 'sponsor', 'partner' => 'partenaire', 'stand' => 'stand', 'option' => 'option'] as $k => $w) {
            if ($n[$k] > 0) {
                $parts[] = $n[$k].' '.$w.($n[$k] > 1 ? 's' : '');
            }
        }
        if (! $parts) {
            return '';
        }
        $last = array_pop($parts);

        return ($parts ? implode(', ', $parts).' et '.$last : $last).(array_sum($n) > 1 ? ' restent' : ' reste').' à vendre';
    }

    /** Personnes ajoutées à l'équipe : notification (application + téléphone) et e-mail. */
    public function welcome(ContactProject $p, array $members, ?User $by): void
    {
        if (! $members) {
            return;
        }
        $company = app('tenant');
        $remaining = $this->remaining($p->id);
        $left = $this->sentence($remaining);
        foreach ($members as $uid => $role) {
            $label = ProjectAccess::ROLES[$role] ?? 'membre';
            $title = 'Vous êtes '.mb_strtolower($label).' sur « '.$p->name.' »';
            $body = $left !== '' ? $left.'.' : 'Ouvrez Événements & salons pour voir le projet.';
            AppNotification::send($company->id, [(int) $uid], 'project_team', $title, $body, 'evenements', (string) ($remaining[0]['event_id'] ?? ''));
            $this->mail($company, (int) $uid, $title, $p, $label, $remaining, $by);
        }
    }

    protected function mail(Company $company, int $uid, string $title, ContactProject $p, string $label, array $remaining, ?User $by): void
    {
        $u = User::find($uid);
        if (! $u?->email || ! $u->is_active) {
            return;
        }
        $cur = $company->currency ?: 'XOF';
        $money = fn ($v) => number_format($v, 0, ',', ' ').' '.(in_array($cur, ['XOF', 'XAF'], true) ? 'F CFA' : $cur);
        $rows = '';
        $text = [];
        foreach ($remaining as $ev) {
            $rows .= '<h3 style="margin:18px 0 6px;font-size:15px">'.e($ev['event']).'</h3><table style="border-collapse:collapse;width:100%;font-size:14px">';
            if ($ev['stands'] > 0) {
                $rows .= '<tr><td style="padding:4px 0">Stands</td><td style="padding:4px 0;text-align:right"><b>'.$ev['stands'].'</b> libre(s)</td></tr>';
                $text[] = $ev['event'].' — stands : '.$ev['stands'].' libre(s)';
            }
            foreach ($ev['offers'] as $o) {
                $rows .= '<tr><td style="padding:4px 0">'.e($o['name']).' · '.$money($o['price']).'</td><td style="padding:4px 0;text-align:right"><b>'.$o['left'].'</b> sur '.$o['quantity'].'</td></tr>';
                $text[] = $ev['event'].' — '.$o['name'].' ('.$money($o['price']).') : '.$o['left'].' sur '.$o['quantity'];
            }
            $rows .= '</table>';
        }
        $url = rtrim((string) config('app.url'), '/').'/app/';
        $intro = ($by ? e($by->name).' vous a ajouté' : 'Vous avez été ajouté').' à l\'équipe du projet <b>'.e($p->name).'</b> comme <b>'.e(mb_strtolower($label)).'</b>.';
        $html = '<div style="font-family:Arial,sans-serif;max-width:560px;color:#0e1a3a"><p>Bonjour '.e($u->name).',</p><p>'.$intro.'</p>'
            .($rows ? '<p>Voici ce qui reste à vendre :</p>'.$rows : '')
            .'<p style="margin-top:18px">Pour enregistrer une vente : <b>Événements &amp; salons</b> → l\'événement → <b>Réservations</b> → <b>+ Réservation</b>.</p>'
            .'<p><a href="'.e($url).'" style="display:inline-block;background:#1d4ed8;color:#fff;padding:10px 18px;border-radius:8px;text-decoration:none">Ouvrir l\'ERP</a></p>'
            .'<p style="color:#64748b;font-size:12px">'.e($company->name).'</p></div>';
        try {
            app(\App\Messaging\MessagingService::class)->send($company, 'email', new \App\Messaging\Message(
                to: $u->email, toName: $u->name, subject: $title, html: $html,
                text: strip_tags(str_replace('<br>', "\n", $intro))."\n\n".implode("\n", $text)."\n\n".$url, replyTo: $by?->email ?: $company->email,
            ), 'project-team:'.$p->id, $by?->id);
        } catch (\Throwable $e) {
            Log::info('Équipe projet : e-mail non envoyé', ['error' => $e->getMessage()]);
        }
    }

    /** Après une réservation : l'équipe est prévenue quand une offre n'a plus qu'une place, puis quand elle est complète. */
    public function checkThresholds(Booking $b): void
    {
        $e = $b->event;
        $ids = collect($b->items ?? [])->pluck('package_id')->filter()->unique()->all();
        if (! $e || ! $ids) {
            return;
        }
        foreach (Package::where('event_id', $e->id)->whereIn('id', $ids)->whereNotNull('quantity')->where('quantity', '>', 0)->get() as $p) {
            $left = (int) $p->quantity - $p->sold();
            if ($left > 1) {
                Cache::forget('ev-pkg-alert:'.$p->id); // places libérées : l'alerte pourra repartir
                continue;
            }
            $level = $left <= 0 ? 'full' : 'last';
            $key = 'ev-pkg-alert:'.$p->id;
            if (Cache::get($key) === $level) {
                continue;
            }
            Cache::put($key, $level, now()->addDays(120));
            $title = $level === 'full' ? 'Complet : '.$p->name : 'Plus qu\'une place : '.$p->name;
            $body = $e->name.($level === 'full' ? ' — ne proposez plus cette offre.' : ' — '.$p->quantity.' place(s) visée(s), 1 restante.');
            AppNotification::send($e->company_id, $this->audience($e), 'event_booking', $title, $body, 'evenements', $e->id);
        }
    }

    /** Équipe du projet de l'événement, et responsables des événements. */
    protected function audience(Event $e): array
    {
        $ids = [];
        if ($e->ct_project_id) {
            foreach (ProjectAccess::team($e->ct_project_id) as $m) {
                if ($m['role'] !== 'viewer') {
                    $ids[] = $m['user_id'];
                }
            }
        }
        foreach (User::where('company_id', $e->company_id)->where('is_active', true)->get() as $u) {
            if ($u->hasPermission('evenements.manage') && ! $u->is_super_admin) {
                $ids[] = $u->id;
            }
        }

        return array_values(array_unique($ids));
    }
}
