<?php

namespace App\Modules\Billetterie;

use App\Support\Localites;
use App\Messaging\Message;
use App\Messaging\MessagingService;
use App\Models\Company;
use App\Modules\Billetterie\Models\Checkin;
use App\Modules\Billetterie\Models\Ticket;
use App\Modules\Billetterie\Models\TicketOrder;
use App\Modules\Billetterie\Models\TicketType;
use App\Modules\Evenements\Models\Event;
use Carbon\Carbon;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Str;

/**
 * Inscriptions aux événements : formulaire (questions, consentement), e-mail de confirmation avec billets PDF et agenda,
 * contacts versés dans les listes du Marketing, avis des participants après l'événement, statistiques.
 */
class RegistrationService
{
    public const QUESTION_TYPES = ['text' => 'Texte court', 'textarea' => 'Texte long', 'select' => 'Choix dans une liste', 'checkbox' => 'Case à cocher', 'phone' => 'Téléphone', 'number' => 'Nombre'];

    public static function defaults(): array
    {
        return [
            'ask_email' => 'required', // required, optional
            'name_field' => 'split', // split : Prénom + Nom ; single : un seul champ « Nom et prénom » (bornes)
            'ask_company' => true,
            'ask_job' => false,
            'questions' => [],
            'consent_text' => 'J\'accepte de recevoir les informations de {societe} (prochains événements, offres).',
            'ask_consent' => true, // case « J'accepte de recevoir les informations » (bornes et page d'inscription)
            'confirmation_message' => 'Votre inscription est confirmée. Présentez le QR code de votre billet à l\'entrée.',
            'global_list' => true,
            // Provenance : off, optional, required
            'ask_city' => 'optional',
            'ask_country' => 'off',
            'default_country' => 'Côte d\'Ivoire',
            // Bornes d'accueil
            'kiosk_welcome' => 'Bienvenue ! Inscrivez-vous en une minute pour entrer au salon.',
            'kiosk_type_id' => null,
            'kiosk_color' => null, // couleur des bornes (#RRGGBB), sinon bleu nuit
            'kiosk_logo' => true, // logo de la société sur les bornes et les tickets
            // Visiteur qui revient un autre jour (numéro tapé, QR code présenté) : e-mail de bienvenue du jour
            'welcome_back_email' => true,
            // Informations de chaque jour (programme, horaires, plan…) : { 'AAAA-MM-JJ': 'texte' }, reprises dans les e-mails
            'day_messages' => [],
        ];
    }

    public function form(Event $e): array
    {
        $f = array_replace(self::defaults(), (array) ($e->registration ?? []));
        $f['questions'] = array_values(array_filter((array) $f['questions'], fn ($q) => ! empty($q['label'])));

        return $f;
    }

    public static function cleanForm(array $v): array
    {
        $q = [];
        foreach ((array) ($v['questions'] ?? []) as $i => $x) {
            if (trim((string) ($x['label'] ?? '')) === '') {
                continue;
            }
            $type = array_key_exists($x['type'] ?? '', self::QUESTION_TYPES) ? $x['type'] : 'text';
            $q[] = ['id' => $x['id'] ?? 'q'.Str::random(6), 'label' => Str::limit(trim($x['label']), 160, ''), 'type' => $type, 'required' => (bool) ($x['required'] ?? false),
                'options' => $type === 'select' ? array_values(array_filter(array_map(fn ($o) => Str::limit(trim((string) $o), 80, ''), (array) ($x['options'] ?? [])))) : []];
        }

        $out = array_intersect_key(array_replace(self::defaults(), $v, ['questions' => array_slice($q, 0, 20)]), self::defaults());
        foreach (['ask_city', 'ask_country'] as $k) {
            $out[$k] = in_array($out[$k], ['off', 'optional', 'required'], true) ? $out[$k] : 'off';
        }
        $out['name_field'] = $out['name_field'] === 'single' ? 'single' : 'split';
        $out['ask_consent'] = (bool) $out['ask_consent'];
        $out['default_country'] = Str::limit(trim((string) $out['default_country']), 80, '');
        $out['kiosk_welcome'] = Str::limit(trim((string) $out['kiosk_welcome']), 300, '');
        $out['kiosk_type_id'] = Str::isUuid((string) $out['kiosk_type_id']) ? $out['kiosk_type_id'] : null;
        $out['kiosk_color'] = preg_match('/^#[0-9A-Fa-f]{6}$/', (string) $out['kiosk_color']) ? strtoupper($out['kiosk_color']) : null;
        $out['kiosk_logo'] = (bool) $out['kiosk_logo'];
        $out['welcome_back_email'] = (bool) $out['welcome_back_email'];
        $days = [];
        foreach ((array) $out['day_messages'] as $d => $text) {
            $text = Str::limit(trim((string) $text), 2000, '');
            if (preg_match('/^\d{4}-\d{2}-\d{2}$/', (string) $d) && $text !== '' && count($days) < 60) {
                $days[$d] = $text;
            }
        }
        ksort($days);
        $out['day_messages'] = $days;

        return $out;
    }

    /** Réponses validées, ou exception avec le premier message d'erreur. */
    public function answers(Event $e, array $input): array
    {
        $out = [];
        foreach ($this->form($e)['questions'] as $q) {
            $v = $input[$q['id']] ?? null;
            $v = is_string($v) ? trim($v) : $v;
            if ($q['type'] === 'checkbox') {
                $v = (bool) $v;
            }
            if ($q['required'] && ($v === null || $v === '' || $v === false)) {
                throw new \DomainException('Répondez à « '.$q['label'].' ».');
            }
            if ($q['type'] === 'select' && $v !== null && $v !== '' && ! in_array($v, $q['options'], true)) {
                throw new \DomainException('Choix non valable pour « '.$q['label'].' ».');
            }
            if ($v !== null && $v !== '') {
                $out[] = ['id' => $q['id'], 'label' => $q['label'], 'value' => is_bool($v) ? ($v ? 'Oui' : 'Non') : Str::limit((string) $v, 1000, '')];
            }
        }

        return $out;
    }

    // ------------------------------------------------------------------ Marketing

    /** Liste « Inscrits — événement » (créée au besoin) et, avec le consentement, la liste générale des abonnés événements. */
    public function capture(TicketOrder $o): ?int
    {
        $c = app('tenant');
        if (! $c->hasModule('marketing') || (! $o->buyer_email && ! $o->buyer_phone)) {
            return null;
        }
        $e = Event::find($o->event_id);
        $L = \App\Modules\Marketing\Models\MkList::class;
        $list = $e->mk_list_id ? $L::find($e->mk_list_id) : null;
        if (! $list) {
            $list = $L::create(['name' => Str::limit('Inscrits — '.$e->name, 250, ''), 'description' => 'Inscrits à l\'événement du '.$e->start_date->format('d/m/Y').' (ajout automatique)']);
            $e->forceFill(['mk_list_id' => $list->id])->saveQuietly();
        }
        $C = \App\Modules\Marketing\Models\Contact::class;
        $contact = $o->buyer_email ? $C::where('email', mb_strtolower(trim($o->buyer_email)))->first() : null;
        if (! $contact && $o->buyer_phone) {
            $digits = substr(preg_replace('/\D/', '', $o->buyer_phone), -8);
            $contact = $C::whereNotNull('phone')->get()->first(fn ($x) => substr(preg_replace('/\D/', '', (string) $x->phone), -8) === $digits);
        }
        $contact ??= new $C(['source' => 'event']);
        $name = trim($o->buyer_name);
        [$first, $last] = str_contains($name, ' ') ? explode(' ', $name, 2) : [$name, null];
        $contact->first_name ??= $first;
        $contact->last_name ??= $last;
        $contact->email ??= $o->buyer_email ? mb_strtolower(trim($o->buyer_email)) : null;
        $contact->phone ??= $o->buyer_phone;
        if ($o->buyer_company) {
            $contact->company_name ??= $o->buyer_company;
        }
        $tags = collect(explode(',', (string) $contact->tags))->map(fn ($t) => trim($t))->filter()->push('événement')->unique()->implode(', ');
        $contact->tags = Str::limit($tags, 250, '');
        if ($o->consent) {
            $contact->opt_in = $contact->opt_in === 'pending' ? 'confirmed' : ($contact->opt_in ?? 'confirmed');
            $contact->consent_at ??= now();
            if ($o->buyer_email) {
                $contact->unsubscribed_email_at = null;
            }
        }
        $contact->last_activity_at = now();
        $contact->save();
        $contact->lists()->syncWithoutDetaching([$list->id]);
        if ($o->consent && $this->form($e)['global_list']) {
            $g = $L::firstOrCreate(['name' => 'Abonnés événements'], ['description' => 'Participants ayant accepté de recevoir vos informations (ajout automatique)']);
            $contact->lists()->syncWithoutDetaching([$g->id]);
        }

        return $contact->id;
    }

    // ------------------------------------------------------------------ confirmation

    /** Billets en PDF : une page par billet avec QR code, événement, lieu, titulaire. */
    public function ticketsPdf(Company $c, Event $e, iterable $tickets): string
    {
        $pdf = new \TCPDF('P', 'mm', 'A4', true, 'UTF-8');
        $pdf->setPrintHeader(false);
        $pdf->setPrintFooter(false);
        $pdf->SetMargins(18, 18, 18);
        $types = TicketType::where('event_id', $e->id)->pluck('name', 'id');
        foreach ($tickets as $t) {
            $pdf->AddPage();
            $pdf->SetFillColor(11, 27, 58);
            $pdf->Rect(0, 0, 210, 52, 'F');
            $pdf->SetTextColor(255, 255, 255);
            $pdf->SetFont('dejavusans', 'B', 20);
            $pdf->SetXY(18, 14);
            $pdf->MultiCell(174, 9, $e->name, 0, 'L');
            $pdf->SetFont('dejavusans', '', 11);
            $pdf->SetX(18);
            $when = ucfirst($e->start_date->locale('fr')->isoFormat('dddd D MMMM YYYY')).($e->end_date && ! $e->end_date->eq($e->start_date) ? ' — '.$e->end_date->locale('fr')->isoFormat('D MMMM YYYY') : '');
            $pdf->MultiCell(174, 6, $when.($e->venue ? ' · '.$e->venue : '').($e->city ? ', '.$e->city : ''), 0, 'L');
            $pdf->SetTextColor(11, 27, 58);
            $pdf->write2DBarcode($t->code, 'QRCODE,M', 18, 66, 70, 70, ['border' => false, 'padding' => 0, 'fgcolor' => [11, 27, 58], 'bgcolor' => false]);
            $pdf->SetXY(98, 66);
            $pdf->SetFont('dejavusans', 'B', 16);
            $pdf->MultiCell(94, 8, (string) ($t->holder_name ?: 'Participant'), 0, 'L');
            $pdf->SetX(98);
            $pdf->SetFont('dejavusans', '', 11);
            $lines = array_filter([$t->company_name, $types[$t->type_id] ?? null, 'Billet '.$t->code, $t->price > 0 ? number_format($t->price, 0, ',', ' ').' '.($e->currency ?: $c->currency) : 'Entrée gratuite']);
            foreach ($lines as $l) {
                $pdf->SetX(98);
                $pdf->MultiCell(94, 6, $l, 0, 'L');
            }
            $pdf->SetXY(18, 146);
            $pdf->SetFont('dejavusans', '', 10);
            $pdf->SetTextColor(91, 107, 133);
            $pdf->MultiCell(174, 5, "Présentez ce QR code à l'entrée, sur votre téléphone ou imprimé. Il n'est valable qu'une fois par jour de validité.\n".$c->name.($c->phone ? ' · '.$c->phone : '').($c->email ? ' · '.$c->email : ''), 0, 'L');
        }

        return $pdf->Output('', 'S');
    }

    /** Fichier agenda (.ics) de l'événement. */
    public static function ics(Company $c, Event $e): string
    {
        $esc = fn ($s) => str_replace([',', ';', "\n"], ['\\,', '\\;', '\\n'], (string) $s);

        return implode("\r\n", ['BEGIN:VCALENDAR', 'VERSION:2.0', 'PRODID:-//Yomara ERP//FR', 'BEGIN:VEVENT', 'UID:'.$e->id.'@yomara.erp', 'DTSTAMP:'.now()->utc()->format('Ymd\THis\Z'),
            'DTSTART;VALUE=DATE:'.$e->start_date->format('Ymd'), 'DTEND;VALUE=DATE:'.$e->end_date->copy()->addDay()->format('Ymd'), 'SUMMARY:'.$esc($e->name),
            'LOCATION:'.$esc(trim(($e->venue ?? '').' '.($e->city ?? ''))), 'DESCRIPTION:'.$esc(Str::limit((string) $e->description, 500)), 'ORGANIZER;CN='.$esc($c->name).':mailto:'.($c->email ?: 'contact@example.com'),
            'END:VEVENT', 'END:VCALENDAR']);
    }

    /** E-mail de confirmation : récapitulatif, QR codes en PDF, agenda ; WhatsApp avec le lien. */
    public function confirm(Company $c, TicketOrder $o): bool
    {
        $e = Event::find($o->event_id);
        $tickets = Ticket::where('order_id', $o->id)->get();
        $form = $this->form($e);
        $free = (float) $o->total <= 0;
        $when = ucfirst($e->start_date->locale('fr')->isoFormat('dddd D MMMM YYYY')).($e->venue ? ' · '.$e->venue : '').($e->city ? ', '.$e->city : '');
        $intro = $free ? strtr($form['confirmation_message'], ['{societe}' => $c->name]) : 'Merci pour votre commande '.$o->number.'. '.strtr($form['confirmation_message'], ['{societe}' => $c->name]);
        $text = "Bonjour {$o->buyer_name},\n\n{$intro}\n\n« {$e->name} »\n{$when}\n".count($tickets)." billet(s) : ".$tickets->pluck('code')->implode(', ')."\n\nVos billets avec leur QR code : ".$o->publicUrl()."\n\n{$c->name}";
        $answers = collect($o->answers ?? [])->map(fn ($a) => '<tr><td style="padding:4px 10px;color:#5B6B85">'.e($a['label']).'</td><td style="padding:4px 10px">'.e($a['value']).'</td></tr>')->implode('');
        $qrAtt = [];
        $qr = $tickets->take(1)->map(function ($t) use (&$qrAtt) {
            [$img, $att] = TicketService::qrMailImage($t->code, 180);
            if ($att) {
                $qrAtt[] = $att;
            }

            return '<div style="text-align:center;margin:16px 0;background:#ffffff;color:#1b2333">'.$img.'<div style="font-family:monospace;font-size:16px;letter-spacing:2px">'.e($t->code).'</div></div>';
        })->implode('');
        $html = '<div style="font-family:Arial,sans-serif;max-width:600px;margin:auto;color:#1b2333;background:#ffffff;line-height:1.5">'
            .'<div style="background:#0B1B3A;color:#fff;padding:22px 24px;border-radius:14px 14px 0 0"><div style="font-size:13px;opacity:.75">'.e($c->name).'</div><div style="font-size:22px;font-weight:bold">'.e($e->name).'</div><div style="opacity:.85">'.e($when).'</div></div>'
            .'<div style="border:1px solid #E3E8F1;border-top:0;padding:22px 24px;border-radius:0 0 14px 14px">'
            .'<p>Bonjour '.e($o->buyer_name).',</p><p>'.e($intro).'</p>'.$qr
            .self::dayBlock($form, self::day($o->registered_at ?? $o->created_at))
            .'<p><b>'.count($tickets).' billet(s)</b> — vos QR codes sont joints en PDF, et l\'événement à ajouter à votre agenda.</p>'
            .($answers ? '<table style="border-collapse:collapse;font-size:13px;margin:10px 0">'.$answers.'</table>' : '')
            .'<p><a href="'.e($o->publicUrl()).'" style="display:inline-block;background:#1F6FEB;color:#fff;padding:12px 20px;border-radius:8px;text-decoration:none;font-weight:bold">Voir mes billets</a></p>'
            .'</div></div>';
        $messaging = app(MessagingService::class);
        $avail = $messaging->available($c);
        $sent = false;
        if ($o->buyer_email && ($avail['email'] ?? null)) {
            $att = [['name' => 'billets-'.Str::slug($e->name).'.pdf', 'data' => $this->ticketsPdf($c, $e, $tickets), 'mime' => 'application/pdf'],
                ['name' => Str::slug($e->name).'.ics', 'data' => self::ics($c, $e), 'mime' => 'text/calendar'], ...$qrAtt];
            try {
                $sent = $messaging->send($c, 'email', new Message(to: $o->buyer_email, subject: ($free ? 'Inscription confirmée — ' : 'Vos billets — ').$e->name, html: $html, text: $text, toName: $o->buyer_name, attachments: $att, replyTo: $c->email), 'billetterie')->ok;
            } catch (\Throwable) {
            }
        }
        if ($o->buyer_phone && ($avail['whatsapp'] ?? null)) {
            try {
                $sent = $messaging->send($c, 'whatsapp', new Message(to: $o->buyer_phone, text: $text, toName: $o->buyer_name), 'billetterie')->ok || $sent;
            } catch (\Throwable) {
            }
        }

        return $sent;
    }

    /** Informations du jour (programme…) mises en forme pour un e-mail, ou rien. */
    protected static function dayBlock(array $form, ?string $day): string
    {
        $text = $day ? ($form['day_messages'][$day] ?? null) : null;
        if (! $text) {
            return '';
        }

        return '<div style="background:#F3F6FB;border-radius:10px;padding:14px 16px;margin:14px 0"><div style="font-weight:bold;margin-bottom:6px">Au programme aujourd\'hui</div>'
            .nl2br(e($text)).'</div>';
    }

    /** Numéro du jour dans l'événement (1 pour le premier jour). */
    protected static function dayNumber(Event $e, string $day): ?int
    {
        if (! $e->start_date) {
            return null;
        }
        $n = (int) $e->start_date->copy()->startOfDay()->diffInDays(Carbon::parse($day)->startOfDay(), false) + 1;

        return $n >= 1 ? $n : null;
    }

    /**
     * Visiteur revenu un autre jour (numéro tapé sur la borne ou QR code présenté) : e-mail de bienvenue du jour,
     * avec ses informations d'inscription, son numéro et son QR code (inchangés) et le programme du jour.
     */
    public function welcomeBack(Company $c, Ticket $t, string $day): bool
    {
        $e = Event::find($t->event_id);
        $o = $t->order_id ? TicketOrder::find($t->order_id) : null;
        $email = $t->holder_email ?: $o?->buyer_email;
        if (! $e || ! $email) {
            return false;
        }
        $form = $this->form($e);
        if (! $form['welcome_back_email']) {
            return false;
        }
        $name = $t->holder_name ?: ($o?->buyer_name ?: 'cher visiteur');
        [$qrImg, $qrAtt] = TicketService::qrMailImage($t->code, 160);
        $first = Str::before(trim($name), ' ') ?: $name;
        $n = self::dayNumber($e, $day);
        $dayLabel = ucfirst(Carbon::parse($day)->locale('fr')->isoFormat('dddd D MMMM'));
        $title = $n && $n > 1 ? 'Bienvenue pour le jour '.$n : 'Bienvenue';
        $where = trim(($e->venue ?? '').($e->city ? ', '.$e->city : ''), ', ');
        $info = array_filter([
            'Numéro' => $t->code,
            'Nom' => $name,
            'Entreprise' => $t->company_name ?: $o?->buyer_company,
            'Téléphone' => $t->holder_phone ?: $o?->buyer_phone,
            'E-mail' => $email,
            'Inscrit le' => $o?->registered_at ? $o->registered_at->timezone(config('app.timezone'))->locale('fr')->isoFormat('D MMMM YYYY [à] HH:mm') : null,
        ]);
        $rows = collect($info)->map(fn ($v, $k) => '<tr><td style="padding:4px 10px;color:#5B6B85">'.e($k).'</td><td style="padding:4px 10px;font-weight:bold">'.e($v).'</td></tr>')->implode('');
        $html = '<div style="font-family:Arial,sans-serif;max-width:600px;margin:auto;color:#1b2333;background:#ffffff;line-height:1.5">'
            .'<div style="background:#0B1B3A;color:#fff;padding:22px 24px;border-radius:14px 14px 0 0"><div style="font-size:13px;opacity:.75">'.e($c->name).'</div><div style="font-size:22px;font-weight:bold">'.e($e->name).'</div><div style="opacity:.85">'.e($dayLabel.($where ? ' · '.$where : '')).'</div></div>'
            .'<div style="border:1px solid #E3E8F1;border-top:0;padding:22px 24px;border-radius:0 0 14px 14px">'
            .'<p style="font-size:18px"><b>'.e($title).', '.e($first).' !</b></p>'
            .'<p>Votre entrée d\'aujourd\'hui est enregistrée. Gardez votre numéro : il reste le même pendant tout l\'événement.</p>'
            .'<div style="text-align:center;margin:16px 0;background:#ffffff;color:#1b2333">'.$qrImg.'<div style="font-family:monospace;font-size:18px;letter-spacing:2px">'.e($t->code).'</div></div>'
            .self::dayBlock($form, $day)
            .'<table style="border-collapse:collapse;font-size:13px;margin:10px 0">'.$rows.'</table>'
            .($o ? '<p><a href="'.e($o->publicUrl()).'" style="display:inline-block;background:#1F6FEB;color:#fff;padding:12px 20px;border-radius:8px;text-decoration:none;font-weight:bold">Voir mon billet</a></p>' : '')
            .'<p>Bonne visite !<br>'.e($c->name).'</p></div></div>';
        $text = "{$title}, {$first} !\n\n« {$e->name} » — {$dayLabel}\nVotre entrée d'aujourd'hui est enregistrée. Votre numéro : {$t->code}\n"
            .(($form['day_messages'][$day] ?? null) ? "\nAu programme aujourd'hui :\n".$form['day_messages'][$day]."\n" : '')
            .($o ? "\nVotre billet : ".$o->publicUrl()."\n" : '')."\nBonne visite !\n{$c->name}";
        $messaging = app(MessagingService::class);
        if (! ($messaging->available($c)['email'] ?? null)) {
            return false;
        }
        try {
            return $messaging->send($c, 'email', new Message(to: $email, subject: $title.' — '.$e->name, html: $html, text: $text, toName: $name, attachments: $qrAtt ? [$qrAtt] : [], replyTo: $c->email), 'billetterie')->ok;
        } catch (\Throwable) {
            return false;
        }
    }

    // ------------------------------------------------------------------ avis

    /** Le lendemain de la fin de l'événement : demande d'avis à chaque participant (une fois). */
    public function requestFeedback(Company $c, ?string $today = null, ?string $eventId = null): int
    {
        $today ??= now()->toDateString();
        $n = 0;
        $messaging = app(MessagingService::class);
        $avail = $messaging->available($c);
        foreach (Event::where('feedback_enabled', true)->whereNull('feedback_sent_at')->where('end_date', '<', $today)->where('end_date', '>=', Carbon::parse($today)->subDays(10)->toDateString())->where('status', '!=', 'cancelled')->when($eventId, fn ($q) => $q->whereKey($eventId))->get() as $e) {
            $e->forceFill(['feedback_sent_at' => now()])->saveQuietly();
            if (! ($avail['email'] ?? null) && ! ($avail['whatsapp'] ?? null)) {
                continue;
            }
            $seen = [];
            foreach (Ticket::where('event_id', $e->id)->where('status', 'valid')->whereIn('kind', ['visitor', 'vip', 'press'])->orderBy('created_at')->orderBy('code')->get() as $t) {
                $key = mb_strtolower((string) ($t->holder_email ?: $t->holder_phone));
                if ($key === '' || isset($seen[$key])) {
                    continue;
                }
                $seen[$key] = true;
                $link = url('/avis/'.$t->token);
                $text = "Bonjour {$t->holder_name},\n\nMerci d'être venu(e) à « {$e->name} ». Votre avis compte : il prend 30 secondes.\n{$link}\n\n{$c->name}";
                $html = '<div style="font-family:Arial,sans-serif;max-width:560px;margin:auto;line-height:1.5"><p>Bonjour '.e((string) $t->holder_name).',</p><p>Merci d\'être venu(e) à <b>'.e($e->name).'</b>. Comment avez-vous trouvé l\'événement ?</p><p>'
                    .collect(range(1, 5))->map(fn ($s) => '<a href="'.e($link.'?note='.$s).'" style="display:inline-block;margin:2px;padding:10px 14px;border-radius:8px;background:#FFF4D6;color:#6B4A0E;text-decoration:none;font-weight:bold">'.str_repeat('★', $s).'</a>')->implode('')
                    .'</p><p style="color:#5B6B85;font-size:12px">'.e($c->name).'</p></div>';
                try {
                    if ($t->holder_email && ($avail['email'] ?? null)) {
                        $messaging->send($c, 'email', new Message(to: $t->holder_email, subject: 'Votre avis sur '.$e->name, html: $html, text: $text, toName: (string) $t->holder_name), 'avis');
                        $n++;
                    } elseif ($t->holder_phone && ($avail['whatsapp'] ?? null)) {
                        $messaging->send($c, 'whatsapp', new Message(to: $t->holder_phone, text: $text), 'avis');
                        $n++;
                    }
                } catch (\Throwable) {
                }
            }
        }

        return $n;
    }

    public function saveFeedback(Ticket $t, array $d): void
    {
        DB::table('ev_feedback')->updateOrInsert(['ticket_id' => $t->id], [
            'company_id' => $t->company_id, 'event_id' => $t->event_id, 'name' => $t->holder_name, 'email' => $t->holder_email,
            'rating' => max(1, min(5, (int) $d['rating'])), 'nps' => isset($d['nps']) && $d['nps'] !== '' ? max(0, min(10, (int) $d['nps'])) : null,
            'comment' => isset($d['comment']) && trim((string) $d['comment']) !== '' ? Str::limit(trim((string) $d['comment']), 3000, '') : null,
            'created_at' => now(), 'updated_at' => now(),
        ]);
    }

    // ------------------------------------------------------------------ statistiques

    public function analytics(Event $e): array
    {
        $orders = TicketOrder::where('event_id', $e->id)->where('status', '!=', 'cancelled')->get();
        $tickets = Ticket::where('event_id', $e->id)->where('status', 'valid')->whereIn('kind', ['visitor', 'vip', 'press'])->get();
        $byDay = $orders->groupBy(fn ($o) => $o->created_at->toDateString())->map(fn ($g, $d) => ['date' => $d, 'orders' => $g->count(), 'tickets' => (int) $g->sum(fn ($o) => collect($o->items)->sum('quantity'))])->sortKeys()->values();
        $cum = 0;
        $byDay = $byDay->map(function ($r) use (&$cum) {
            $cum += $r['tickets'];

            return $r + ['cumulative' => $cum];
        });
        $sources = $orders->groupBy(fn ($o) => $o->source ?: ['online' => 'Site / lien direct', 'kiosk' => 'Bornes d\'accueil'][$o->channel] ?? 'Guichet')->map(fn ($g, $k) => ['source' => $k, 'count' => $g->count()])->sortByDesc('count')->values();
        $answers = [];
        foreach ($this->form($e)['questions'] as $q) {
            $vals = $orders->flatMap(fn ($o) => collect($o->answers ?? [])->where('id', $q['id'])->pluck('value'));
            $answers[] = ['id' => $q['id'], 'label' => $q['label'], 'type' => $q['type'], 'count' => $vals->count(),
                'distribution' => in_array($q['type'], ['select', 'checkbox'], true) ? $vals->countBy()->map(fn ($n, $v) => ['value' => (string) $v, 'count' => $n])->sortByDesc('count')->values()->all() : [],
                'samples' => in_array($q['type'], ['text', 'textarea'], true) ? $vals->take(-10)->values()->all() : []];
        }
        $fb = DB::table('ev_feedback')->where('event_id', $e->id)->orderByDesc('created_at')->get();
        $nps = $fb->whereNotNull('nps');
        $promoters = $nps->where('nps', '>=', 9)->count();
        $detractors = $nps->where('nps', '<=', 6)->count();
        $companies = $orders->filter(fn ($o) => trim((string) $o->buyer_company) !== '')->groupBy(fn ($o) => mb_strtolower(trim($o->buyer_company)))
            ->mapWithKeys(fn ($g) => [trim($g->first()->buyer_company) => $g->count()])->sortDesc()->take(10);

        return [
            'registrations' => $orders->count(), 'tickets' => $tickets->count(),
            'free' => $orders->where('total', '<=', 0)->count(), 'paid' => $orders->where('total', '>', 0)->where('status', 'paid')->count(), 'pending' => $orders->where('status', 'pending')->count(),
            'checked_in' => $tickets->whereNotNull('checked_in_at')->count(),
            'attendance_rate' => $tickets->count() ? round($tickets->whereNotNull('checked_in_at')->count() * 100 / $tickets->count(), 1) : null,
            'with_email' => $orders->whereNotNull('buyer_email')->count(), 'consent' => $orders->where('consent', true)->count(),
            'mk_list_id' => $e->mk_list_id, 'list_contacts' => $e->mk_list_id ? DB::table('mk_list_contact')->where('list_id', $e->mk_list_id)->count() : 0,
            'by_day' => $byDay->all(), 'sources' => $sources->all(), 'answers' => $answers,
            'top_companies' => $companies->map(fn ($n, $k) => ['name' => $k, 'count' => $n])->values()->all(),
            'feedback' => [
                'count' => $fb->count(), 'rating' => $fb->count() ? round($fb->avg('rating'), 2) : null,
                'stars' => collect(range(1, 5))->mapWithKeys(fn ($s) => [$s => $fb->where('rating', $s)->count()])->all(),
                'nps' => $nps->count() ? (int) round(($promoters - $detractors) * 100 / $nps->count()) : null,
                'comments' => $fb->whereNotNull('comment')->take(50)->map(fn ($f) => ['name' => $f->name, 'rating' => $f->rating, 'nps' => $f->nps, 'comment' => $f->comment, 'date' => Carbon::parse($f->created_at)->toDateString()])->values()->all(),
                'requested_at' => $e->feedback_sent_at?->toIso8601String(),
            ],
            'checkins_by_hour' => Checkin::where('event_id', $e->id)->where('purpose', 'entry')->where('result', 'ok')->get()->groupBy(fn ($x) => $x->scanned_at->format('Y-m-d H:00'))->map->count()->sortKeys()->all(),
        ];
    }

    // ------------------------------------------------------------------ fréquentation (bornes d'accueil)

    /** Jour local d'un instant (fuseau de l'application). */
    protected static function day($at): ?string
    {
        return $at ? Carbon::parse($at)->timezone(config('app.timezone'))->toDateString() : null;
    }

    /** Ville / pays écrits de façons différentes (« abidjan », « ABIDJAN ») regroupés. */
    protected static function place(?string $v): ?string
    {
        $v = trim(preg_replace('/\s+/', ' ', (string) $v));

        return $v === '' ? null : (Localites::canonical($v) ?? mb_convert_case(mb_strtolower($v), MB_CASE_TITLE));
    }

    /**
     * Fréquentation de l'événement : inscrits et entrées par jour, par borne et par heure, visiteurs uniques,
     * nouveaux et revenants, provenance (ville, pays, canal), réponses aux questions.
     * Les entrées comptent les visiteurs (billets visiteur, VIP, presse) ; les badges exposants et organisation sont à part.
     */
    public function attendance(Event $e): array
    {
        $tz = config('app.timezone');
        $orders = TicketOrder::where('event_id', $e->id)->where('status', '!=', 'cancelled')->get();
        $visitorKinds = ['visitor', 'vip', 'press'];
        $tickets = Ticket::where('event_id', $e->id)->where('status', 'valid')->get(['id', 'kind', 'order_id', 'checked_in_at']);
        $kindOf = $tickets->pluck('kind', 'id');
        $checks = Checkin::where('event_id', $e->id)->where('purpose', 'entry')->orderBy('scanned_at')->get(['ticket_id', 'scanned_at', 'gate', 'result']);
        $ok = $checks->where('result', 'ok')->filter(fn ($c) => $c->ticket_id);

        // jours : ceux de l'événement, plus tout jour qui a des données
        $days = [];
        if ($e->start_date) {
            for ($d = $e->start_date->copy(); $d->lte($e->end_date ?? $e->start_date) && count($days) < 60; $d->addDay()) {
                $days[$d->toDateString()] = true;
            }
        }
        $regDay = fn ($o) => self::day($o->registered_at ?? $o->created_at);
        foreach ($orders as $o) {
            $days[$regDay($o)] = true;
        }
        foreach ($ok as $c) {
            $days[self::day($c->scanned_at)] = true;
        }
        ksort($days);

        // visiteurs entrés : premier jour de présence de chaque billet
        $firstDay = [];
        $daySets = [];
        $staffDay = [];
        foreach ($ok as $c) {
            $d = self::day($c->scanned_at);
            if (! in_array($kindOf[$c->ticket_id] ?? 'visitor', $visitorKinds, true)) {
                $staffDay[$d][$c->ticket_id] = true;

                continue;
            }
            $firstDay[$c->ticket_id] ??= $d;
            $daySets[$d][$c->ticket_id] = true;
        }
        $kioskNames = $orders->pluck('kiosk')->merge($ok->pluck('gate'))->filter()->unique()->sort()->values();

        $byDay = [];
        foreach (array_keys($days) as $d) {
            $regs = $orders->filter(fn ($o) => $regDay($o) === $d);
            $entered = array_keys($daySets[$d] ?? []);
            $new = count(array_filter($entered, fn ($id) => $firstDay[$id] === $d));
            $hours = [];
            foreach ($ok as $c) {
                if (self::day($c->scanned_at) === $d && in_array($kindOf[$c->ticket_id] ?? 'visitor', $visitorKinds, true)) {
                    $h = (int) Carbon::parse($c->scanned_at)->timezone($tz)->format('G');
                    $hours[$h] = ($hours[$h] ?? 0) + 1;
                }
            }
            ksort($hours);
            $peak = $hours ? array_search(max($hours), $hours, true) : null;
            $byDay[] = [
                'date' => $d,
                'registrations' => $regs->count(),
                'kiosk' => $regs->where('channel', 'kiosk')->count(),
                'online' => $regs->where('channel', 'online')->count(),
                'box_office' => $regs->where('channel', 'box_office')->count(),
                'entries' => count($entered),
                'new_visitors' => $new,
                'returning' => count($entered) - $new,
                'badges' => count($staffDay[$d] ?? []),
                'refused' => $checks->where('result', '!=', 'ok')->filter(fn ($c) => self::day($c->scanned_at) === $d)->count(),
                'peak_hour' => $peak,
                'by_hour' => collect($hours)->map(fn ($n, $h) => ['hour' => $h, 'count' => $n])->values()->all(),
            ];
        }

        // évolution par rapport à la veille (jour précédent de la liste) : écart et pourcentage, null quand la veille est à zéro
        $pct = fn ($cur, $prev) => $prev > 0 ? round(($cur - $prev) * 100 / $prev, 1) : null;
        foreach ($byDay as $i => &$row) {
            $prev = $byDay[$i - 1] ?? null;
            foreach (['entries', 'registrations'] as $k) {
                $row[$k.'_diff'] = $prev ? $row[$k] - $prev[$k] : null;
                $row[$k.'_change'] = $prev ? $pct($row[$k], $prev[$k]) : null;
            }
        }
        unset($row);

        // par borne : inscriptions (borne d'inscription) et entrées (point de contrôle) de chaque jour
        $byKiosk = [];
        foreach ($kioskNames as $k) {
            $row = ['name' => $k, 'registrations' => 0, 'entries' => 0, 'days' => []];
            foreach (array_keys($days) as $d) {
                $r = $orders->filter(fn ($o) => $o->kiosk === $k && $regDay($o) === $d)->count();
                $en = $ok->filter(fn ($c) => $c->gate === $k && self::day($c->scanned_at) === $d && in_array($kindOf[$c->ticket_id] ?? 'visitor', $visitorKinds, true))->pluck('ticket_id')->unique()->count();
                $row['days'][] = ['date' => $d, 'registrations' => $r, 'entries' => $en];
                $row['registrations'] += $r;
                $row['entries'] += $en;
            }
            $byKiosk[] = $row;
        }
        // classement des bornes : inscriptions d'abord, puis visiteurs accueillis ; part des inscriptions aux bornes et meilleur jour
        $kioskRegs = max(1, array_sum(array_column($byKiosk, 'registrations')));
        usort($byKiosk, fn ($a, $b) => [$b['registrations'], $b['entries'], $a['name']] <=> [$a['registrations'], $a['entries'], $b['name']]);
        foreach ($byKiosk as $i => &$row) {
            $row['rank'] = $i + 1;
            $row['share'] = (float) round($row['registrations'] * 100 / $kioskRegs, 1);
            $top = collect($row['days'])->sortByDesc('registrations')->first();
            $row['best_day'] = $top && $top['registrations'] > 0 ? $top['date'] : null;
        }
        unset($row);

        $count = fn ($col) => $col->filter()->countBy()->sortDesc()->map(fn ($n, $k) => ['name' => (string) $k, 'count' => $n])->values();
        $cities = $count($orders->map(fn ($o) => self::place($o->buyer_city)));
        $countries = $count($orders->map(fn ($o) => self::place($o->buyer_country)));
        $channels = $orders->groupBy('channel')->map(fn ($g, $k) => ['name' => ['kiosk' => 'Bornes', 'online' => 'En ligne', 'box_office' => 'Guichet'][$k] ?? $k, 'count' => $g->count()])->sortByDesc('count')->values();
        // villes et communes : inscrits, visiteurs venus et entrées de chaque jour, communes d'Abidjan regroupées sous Abidjan
        $placeOf = $orders->mapWithKeys(fn ($o) => [$o->id => self::place($o->buyer_city)]);
        $visitorTickets = $tickets->whereIn('kind', $visitorKinds)->pluck('order_id', 'id');
        $dayKeys = array_keys($days);
        $blank = fn ($name) => ['name' => $name, 'registrations' => 0, 'visitors' => 0, 'days' => array_fill_keys($dayKeys, 0)];
        $places = [];
        $add = function (string $city, string $commune, string $field, ?string $day = null) use (&$places, $blank) {
            $places[$city] ??= $blank($city) + ['communes' => []];
            $day ? $places[$city]['days'][$day]++ : $places[$city][$field]++;
            if ($commune !== $city) {
                $places[$city]['communes'][$commune] ??= $blank($commune);
                $day ? $places[$city]['communes'][$commune]['days'][$day]++ : $places[$city]['communes'][$commune][$field]++;
            }
        };
        $nowhere = 'Non renseignée';
        foreach ($orders as $o) {
            $p = $placeOf[$o->id] ?? null;
            $p ? $add(Localites::cityOf($p), $p, 'registrations') : $add($nowhere, $nowhere, 'registrations');
        }
        foreach ($firstDay as $ticketId => $d) {
            $p = $placeOf[$visitorTickets[$ticketId] ?? ''] ?? null;
            $p ? $add(Localites::cityOf($p), $p, 'visitors') : $add($nowhere, $nowhere, 'visitors');
        }
        foreach ($daySets as $d => $set) {
            foreach (array_keys($set) as $ticketId) {
                $p = $placeOf[$visitorTickets[$ticketId] ?? ''] ?? null;
                $p ? $add(Localites::cityOf($p), $p, 'days', $d) : $add($nowhere, $nowhere, 'days', $d);
            }
        }
        $shape = fn ($r) => array_merge($r, ['days' => collect($r['days'])->map(fn ($n, $d) => ['date' => $d, 'entries' => $n])->values()->all()]);
        $places = collect($places)
            ->map(fn ($r) => $shape(array_merge($r, ['communes' => collect($r['communes'])->sortByDesc('registrations')->map($shape)->values()->all()])))
            ->sortBy(fn ($r) => [$r['name'] === $nowhere ? 1 : 0, -$r['registrations'], $r['name']])->values()->all();

        $unique = count($firstDay);
        $entries = array_sum(array_column($byDay, 'entries'));
        $eventDays = collect($byDay)->filter(fn ($r) => $r['entries'] > 0)->count();
        $best = collect($byDay)->sortByDesc('entries')->first();
        $an = $this->analytics($e);

        return [
            'event' => ['id' => $e->id, 'name' => $e->name, 'start_date' => $e->start_date?->toDateString(), 'end_date' => $e->end_date?->toDateString(), 'venue' => $e->venue, 'city' => $e->city],
            'totals' => [
                'registrations' => $orders->count(),
                'kiosk_registrations' => $orders->where('channel', 'kiosk')->count(),
                'unique_visitors' => $unique,
                'entries' => $entries,
                'average_per_day' => $eventDays ? round($entries / $eventDays, 1) : 0,
                'returning_visitors' => collect($daySets)->flatMap(fn ($set) => array_keys($set))->countBy()->filter(fn ($n) => $n > 1)->count(),
                'registered_not_entered' => $tickets->whereIn('kind', $visitorKinds)->whereNull('checked_in_at')->count(),
                'with_email' => $orders->filter(fn ($o) => $o->buyer_email)->count(),
                'with_phone' => $orders->filter(fn ($o) => $o->buyer_phone)->count(),
                'consent' => $orders->where('consent', true)->count(),
                'best_day' => $best && $best['entries'] > 0 ? ['date' => $best['date'], 'entries' => $best['entries']] : null,
                'capacity' => $e->capacity,
            ],
            'days' => $byDay,
            'kiosks' => $byKiosk,
            'cities' => $cities->take(20)->all(),
            'places' => $places,
            'countries' => $countries->take(20)->all(),
            'channels' => $channels->all(),
            // lien partagé (?source=facebook…) : seulement les inscriptions qui en indiquent un ; le canal est déjà dans « channels »
            'sources' => $count($orders->map(fn ($o) => $o->source))->map(fn ($x) => ['source' => $x['name'], 'count' => $x['count']])->all(),
            'answers' => $an['answers'],
            'top_companies' => $an['top_companies'],
        ];
    }

    /** Liste des inscrits pour Excel : coordonnées, provenance, réponses, jours de présence. */
    /**
     * Une ligne par billet ou badge émis (avec les coordonnées de l'inscrit et ses réponses au formulaire).
     * [$ids] limite aux billets choisis dans la liste (filtres de l'écran) ; null = tous.
     *
     * @return array{0: list<string>, 1: list<list<mixed>>, 2: list<array<string, mixed>>}
     */
    public function ticketRows(Event $e, ?array $ids = null): array
    {
        $tz = config('app.timezone');
        $form = $this->form($e);
        $tickets = Ticket::where('event_id', $e->id)->when($ids !== null, fn ($q) => $q->whereIn('id', $ids))->orderBy('code')->get();
        $orders = TicketOrder::whereIn('id', $tickets->pluck('order_id')->filter()->unique())->get()->keyBy('id');
        $types = TicketType::where('event_id', $e->id)->pluck('name', 'id');
        $presence = Checkin::where('event_id', $e->id)->where('purpose', 'entry')->where('result', 'ok')->whereIn('ticket_id', $tickets->pluck('id'))->get(['ticket_id', 'scanned_at'])
            ->groupBy('ticket_id')->map(fn ($g) => $g->map(fn ($c) => self::day($c->scanned_at))->unique()->sort()->values());
        $head = ['Numéro', 'Catégorie', 'Tarif', 'Statut', 'Nom', 'Société', 'Téléphone', 'E-mail', 'Fonction', 'Ville', 'Pays', 'Connu par'];
        foreach ($form['questions'] as $q) {
            $head[] = $q['label'];
        }
        array_push($head, 'Inscrit le', 'Heure', 'Canal', 'Borne', 'Accepte les informations', 'Entrées', 'Jours de présence');
        $rows = $flat = [];
        foreach ($tickets as $t) {
            $o = $t->order_id ? $orders[$t->order_id] ?? null : null;
            $at = ($o?->registered_at ?? $o?->created_at ?? $t->created_at)?->copy()->timezone($tz);
            $days = $presence[$t->id] ?? collect();
            $row = [$t->code, TicketType::KINDS[$t->kind] ?? $t->kind, $types[$t->type_id] ?? '', $t->status === 'cancelled' ? 'Annulé' : 'Valide',
                $t->holder_name ?: $o?->buyer_name, $t->company_name ?: $o?->buyer_company, $t->holder_phone ?: $o?->buyer_phone, $t->holder_email ?: $o?->buyer_email,
                $o?->buyer_job, self::place($o?->buyer_city), self::place($o?->buyer_country), $o?->source];
            $ans = collect($o?->answers ?? [])->keyBy('id');
            foreach ($form['questions'] as $q) {
                $v = $ans[$q['id']]['value'] ?? null;
                $row[] = is_array($v) ? implode(', ', $v) : $v;
            }
            array_push($row, $at?->format('d/m/Y'), $at?->format('H:i'), $o ? (['kiosk' => 'Borne', 'online' => 'En ligne', 'box_office' => 'Guichet'][$o->channel] ?? $o->channel) : '',
                $o?->kiosk, $o ? ($o->consent ? 'Oui' : 'Non') : '', (int) $t->checkins_count,
                $days->map(fn ($d) => Carbon::parse($d)->format('d/m'))->implode(', '));
            $rows[] = $row;
            $flat[] = array_combine($head, array_map(fn ($v) => $v === null ? '' : (string) $v, $row));
        }

        return [$head, $rows, $flat];
    }

    public function attendanceRows(Event $e): array
    {
        $tz = config('app.timezone');
        $form = $this->form($e);
        $orders = TicketOrder::where('event_id', $e->id)->where('status', '!=', 'cancelled')->get()->sortBy(fn ($o) => ($o->registered_at ?? $o->created_at)->timestamp);
        $tickets = Ticket::where('event_id', $e->id)->get(['id', 'order_id', 'code']);
        $byOrder = $tickets->groupBy('order_id');
        $presence = Checkin::where('event_id', $e->id)->where('purpose', 'entry')->where('result', 'ok')->whereNotNull('ticket_id')->get(['ticket_id', 'scanned_at'])
            ->groupBy('ticket_id')->map(fn ($g) => $g->map(fn ($c) => self::day($c->scanned_at))->unique()->sort()->values());
        $head = ['Date d\'inscription', 'Heure', 'Canal', 'Borne', 'Nom', 'Téléphone', 'E-mail', 'Société', 'Fonction', 'Ville', 'Pays', 'Connu par'];
        foreach ($form['questions'] as $q) {
            $head[] = $q['label'];
        }
        array_push($head, 'Accepte les informations', 'Jours de présence', 'Nombre de jours', 'Billet');
        $rows = [];
        foreach ($orders as $o) {
            $at = ($o->registered_at ?? $o->created_at)->copy()->timezone($tz);
            $ts = $byOrder[$o->id] ?? collect();
            $days = $ts->flatMap(fn ($t) => $presence[$t->id] ?? [])->unique()->sort()->values();
            $row = [$at->format('d/m/Y'), $at->format('H:i'), ['kiosk' => 'Borne', 'online' => 'En ligne', 'box_office' => 'Guichet'][$o->channel] ?? $o->channel, $o->kiosk,
                $o->buyer_name, $o->buyer_phone, $o->buyer_email, $o->buyer_company, $o->buyer_job, self::place($o->buyer_city), self::place($o->buyer_country), $o->source];
            $ans = collect($o->answers ?? [])->keyBy('id');
            foreach ($form['questions'] as $q) {
                $row[] = $ans[$q['id']]['value'] ?? null;
            }
            array_push($row, $o->consent ? 'Oui' : 'Non', $days->map(fn ($d) => Carbon::parse($d)->format('d/m'))->implode(', '), $days->count(), $ts->pluck('code')->implode(', '));
            $rows[] = $row;
        }

        return [$head, $rows];
    }
}
