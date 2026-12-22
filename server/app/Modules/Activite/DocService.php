<?php

namespace App\Modules\Activite;

use App\Messaging\Message;
use App\Messaging\MessagingService;
use App\Models\AppNotification;
use App\Models\Company;
use App\Models\User;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Str;

/**
 * Rapports rédigés librement : un document fait de blocs (titres, paragraphes, listes, tableaux, images, séparateurs),
 * lu dans l'ERP, exporté en PDF ou Word, envoyé au supérieur (validation), à des collègues et par e-mail.
 */
class DocService
{
    public const TYPES = ['heading', 'paragraph', 'bullets', 'numbered', 'table', 'image', 'divider'];

    public const STATUSES = ['draft' => 'Brouillon', 'sent' => 'Envoyé', 'approved' => 'Validé', 'returned' => 'À compléter'];

    public function __construct(private MessagingService $messaging) {}

    /** Modèle fourni : rapport hebdomadaire de communication (comme le rapport SELAB). */
    public static function builtinTemplate(): array
    {
        $t = fn (array $cols, int $rows = 2) => ['type' => 'table', 'columns' => $cols, 'rows' => array_fill(0, $rows, array_fill(0, count($cols), '')), 'bold_first' => true];

        return [
            'name' => 'Rapport hebdomadaire de communication', 'title' => 'RAPPORT HEBDOMADAIRE', 'subtitle' => 'Client — Semaine du … au …',
            'blocks' => [
                ['type' => 'heading', 'text' => 'TÂCHES DE LA SEMAINE'],
                ['type' => 'bullets', 'items' => ['']],
                ['type' => 'heading', 'text' => 'CAMPAGNES DE COMMUNICATION'],
                $t(['Canal', 'Personnes touchées', 'Détail']),
                ['type' => 'heading', 'text' => 'ÉVOLUTION DES RÉSEAUX SOCIAUX'],
                $t(['Réseau', 'Évolution', 'Période'], 1),
                ['type' => 'heading', 'text' => 'PUBLICATIONS'],
                $t(['Publication', 'Publié', 'Réactions', 'Commentaires', 'Partages'], 3),
                ['type' => 'heading', 'text' => 'DIFFICULTÉS RENCONTRÉES'],
                ['type' => 'paragraph', 'text' => ''],
                ['type' => 'heading', 'text' => 'PRIORITÉS DE LA SEMAINE PROCHAINE'],
                ['type' => 'bullets', 'items' => ['']],
            ],
        ];
    }

    /** Blocs nettoyés (types connus, tailles bornées). */
    public static function clean(array $blocks): array
    {
        $s = fn ($v, int $max = 5000) => Str::limit(trim(strip_tags((string) ($v ?? ''))), $max, '');
        $out = [];
        foreach (array_slice($blocks, 0, 300) as $b) {
            $type = $b['type'] ?? null;
            if (! in_array($type, self::TYPES, true)) {
                continue;
            }
            $x = ['type' => $type];
            switch ($type) {
                case 'heading':
                    $x['text'] = $s($b['text'] ?? '', 300);
                    $x['level'] = in_array((int) ($b['level'] ?? 1), [1, 2, 3], true) ? (int) ($b['level'] ?? 1) : 1;
                    break;
                case 'paragraph':
                    $x['text'] = $s($b['text'] ?? '', 20000);
                    break;
                case 'bullets':
                case 'numbered':
                    $x['items'] = array_values(array_map(fn ($i) => $s($i, 2000), array_slice((array) ($b['items'] ?? []), 0, 200)));
                    break;
                case 'table':
                    $cols = array_values(array_map(fn ($c) => $s($c, 200), array_slice((array) ($b['columns'] ?? []), 0, 12)));
                    $n = max(1, count($cols));
                    $x['columns'] = $cols ?: [''];
                    $x['rows'] = array_values(array_map(fn ($row) => array_map(fn ($i) => $s(((array) $row)[$i] ?? '', 2000), range(0, $n - 1)), array_slice((array) ($b['rows'] ?? []), 0, 200)));
                    $x['bold_first'] = (bool) ($b['bold_first'] ?? false);
                    break;
                case 'image':
                    $url = (string) ($b['url'] ?? '');
                    if (! preg_match('#^https?://#', $url)) {
                        continue 2;
                    }
                    $x['url'] = Str::limit($url, 500, '');
                    $x['caption'] = $s($b['caption'] ?? '', 300);
                    break;
            }
            $out[] = $x;
        }

        return $out;
    }

    public function find(Company $c, int $id): object
    {
        return DB::table('ra_docs')->where('company_id', $c->id)->where('id', $id)->first() ?: throw new \DomainException('Rapport introuvable.');
    }

    /** Peut lire : l'auteur, un destinataire, le supérieur, la direction (activite.view_all). */
    public function canRead(object $d, User $u): bool
    {
        return (int) $d->user_id === $u->id || (int) $d->supervisor_id === $u->id || $u->hasPermission('activite.view_all')
            || DB::table('ra_doc_recipients')->where('doc_id', $d->id)->where('user_id', $u->id)->exists();
    }

    public static function periodLabel(?string $a, ?string $b): ?string
    {
        return $a ? ReportService::periodLabel($a, $b ?: $a) : null;
    }

    public function toApi(object $d, User $viewer, bool $full = true): array
    {
        $names = User::withoutGlobalScopes()->whereIn('id', array_filter([$d->user_id, $d->supervisor_id, $d->reviewed_by]))->pluck('name', 'id');
        $rec = DB::table('ra_doc_recipients')->where('doc_id', $d->id)->orderBy('id')->get();
        $mine = (int) $d->user_id === $viewer->id;
        $row = [
            'id' => $d->id, 'title' => $d->title, 'subtitle' => $d->subtitle, 'period_start' => $d->period_start, 'period_end' => $d->period_end,
            'period_label' => self::periodLabel($d->period_start, $d->period_end),
            'status' => $d->status, 'status_label' => self::STATUSES[$d->status] ?? $d->status,
            'user_id' => (int) $d->user_id, 'author' => $names[$d->user_id] ?? null, 'mine' => $mine,
            'supervisor_id' => $d->supervisor_id, 'supervisor' => $names[$d->supervisor_id] ?? null,
            'sent_at' => $d->sent_at ? Carbon::parse($d->sent_at)->toIso8601String() : null, 'updated_at' => Carbon::parse($d->updated_at)->toIso8601String(),
            'message' => $d->message, 'review_comment' => $d->review_comment, 'reviewed_by' => $names[$d->reviewed_by] ?? null,
            'reviewed_at' => $d->reviewed_at ? Carbon::parse($d->reviewed_at)->toIso8601String() : null,
            'unread' => ! $mine && $rec->where('user_id', $viewer->id)->whereNull('read_at')->isNotEmpty(),
            'recipients' => $rec->map(fn ($x) => ['kind' => $x->kind, 'name' => $x->name, 'email' => $x->email, 'format' => $x->format,
                'sent_at' => $x->sent_at, 'read_at' => $x->read_at, 'error' => $x->error])->values(),
            'can' => [
                'edit' => $mine && in_array($d->status, ['draft', 'returned'], true),
                'send' => $mine,
                'delete' => $mine && $d->status === 'draft',
                'review' => $d->status === 'sent' && ((int) $d->supervisor_id === $viewer->id || ($d->supervisor_id && $viewer->hasPermission('activite.view_all') && ! $mine)),
            ],
        ];
        if ($full) {
            $row['blocks'] = json_decode((string) $d->blocks, true) ?: [];
        }

        return $row;
    }

    public function list(Company $c, User $u, string $box): array
    {
        $q = DB::table('ra_docs')->where('company_id', $c->id);
        if ($box === 'mine') {
            $q->where('user_id', $u->id);
        } elseif ($box === 'all' && $u->hasPermission('activite.view_all')) {
            $q->where('status', '!=', 'draft');
        } else {
            $ids = DB::table('ra_doc_recipients')->where('company_id', $c->id)->where('user_id', $u->id)->pluck('doc_id');
            $q->where('user_id', '!=', $u->id)->where(fn ($w) => $w->whereIn('id', $ids)->orWhere('supervisor_id', $u->id))->where('status', '!=', 'draft');
        }

        return $q->orderByDesc('updated_at')->limit(300)->get()->map(fn ($d) => $this->toApi($d, $u, false))->values()->all();
    }

    public function save(Company $c, User $u, ?int $id, array $d): object
    {
        $data = ['title' => Str::limit(trim($d['title'] ?? '') ?: 'Rapport', 200, ''), 'subtitle' => isset($d['subtitle']) ? Str::limit(trim((string) $d['subtitle']), 255, '') : null,
            'period_start' => $d['period_start'] ?? null, 'period_end' => $d['period_end'] ?? ($d['period_start'] ?? null),
            'blocks' => json_encode(self::clean((array) ($d['blocks'] ?? [])), JSON_UNESCAPED_UNICODE), 'updated_at' => now()];
        if ($id) {
            $doc = $this->find($c, $id);
            if ((int) $doc->user_id !== $u->id) {
                throw new \DomainException('Seul l\'auteur modifie ce rapport.');
            }
            if (! in_array($doc->status, ['draft', 'returned'], true)) {
                throw new \DomainException('Ce rapport a été envoyé : dupliquez-le pour en faire une nouvelle version.');
            }
            DB::table('ra_docs')->where('id', $id)->update($data);

            return $this->find($c, $id);
        }
        $tpl = null;
        if (! empty($d['template_id'])) {
            $tpl = $d['template_id'] === 'builtin' ? (object) (self::builtinTemplate() + ['id' => null, 'blocks_arr' => true])
                : DB::table('ra_templates')->where('company_id', $c->id)->where('id', (int) $d['template_id'])->where(fn ($w) => $w->where('shared', true)->orWhere('user_id', $u->id))->first();
            if (! $tpl) {
                throw new \DomainException('Modèle introuvable.');
            }
            if (empty($d['blocks'])) {
                $data['blocks'] = json_encode(self::clean(isset($tpl->blocks_arr) ? $tpl->blocks : (json_decode((string) $tpl->blocks, true) ?: [])), JSON_UNESCAPED_UNICODE);
            }
            if (empty(trim($d['title'] ?? ''))) {
                $data['title'] = $tpl->title ?: $tpl->name;
            }
            $data['subtitle'] ??= $tpl->subtitle;
        }
        $newId = DB::table('ra_docs')->insertGetId($data + ['company_id' => $c->id, 'user_id' => $u->id, 'status' => 'draft', 'template_id' => $tpl?->id ?? null, 'created_at' => now()]);

        return $this->find($c, $newId);
    }

    public function duplicate(Company $c, User $u, int $id): object
    {
        $d = $this->find($c, $id);
        if (! $this->canRead($d, $u)) {
            throw new \DomainException('Rapport introuvable.');
        }
        $newId = DB::table('ra_docs')->insertGetId(['company_id' => $c->id, 'user_id' => $u->id, 'title' => $d->title, 'subtitle' => $d->subtitle,
            'blocks' => $d->blocks, 'status' => 'draft', 'template_id' => $d->template_id, 'created_at' => now(), 'updated_at' => now()]);

        return $this->find($c, $newId);
    }

    /**
     * Envoi : supérieur (à valider), collègues (lecture dans l'ERP), adresses e-mail (PDF ou Word joint).
     *
     * @return array{doc: object, sent: int, failed: array}
     */
    public function send(Company $c, User $u, int $id, array $d): array
    {
        $doc = $this->find($c, $id);
        if ((int) $doc->user_id !== $u->id) {
            throw new \DomainException('Seul l\'auteur envoie ce rapport.');
        }
        $blocks = json_decode((string) $doc->blocks, true) ?: [];
        if (! array_filter($blocks, fn ($b) => trim(implode('', array_map(fn ($v) => is_array($v) ? json_encode($v) : (string) $v, array_diff_key($b, ['type' => 1, 'level' => 1, 'bold_first' => 1])))) !== '' && $b['type'] !== 'divider')) {
            throw new \DomainException('Le rapport est vide : rédigez-le avant de l\'envoyer.');
        }
        $sup = ! empty($d['supervisor_id']) ? User::where('company_id', $c->id)->where('is_active', true)->find((int) $d['supervisor_id']) : null;
        if (! empty($d['supervisor_id']) && (! $sup || $sup->id === $u->id)) {
            throw new \DomainException('Choisissez un supérieur (une autre personne de la société).');
        }
        $users = User::where('company_id', $c->id)->where('is_active', true)->whereIn('id', array_map('intval', (array) ($d['user_ids'] ?? [])))->where('id', '!=', $u->id)->get();
        $emails = array_values(array_unique(array_filter(array_map(fn ($e) => mb_strtolower(trim((string) $e)), (array) ($d['emails'] ?? [])), fn ($e) => filter_var($e, FILTER_VALIDATE_EMAIL))));
        if (! $sup && $users->isEmpty() && ! $emails) {
            throw new \DomainException('Choisissez au moins un destinataire.');
        }
        $format = ($d['format'] ?? 'pdf') === 'word' ? 'word' : 'pdf';
        $message = isset($d['message']) ? Str::limit(trim((string) $d['message']), 2000, '') : null;
        $upd = ['message' => $message ?: $doc->message, 'updated_at' => now()];
        if ($sup) {
            $upd += ['status' => 'sent', 'supervisor_id' => $sup->id, 'sent_at' => now(), 'reviewed_by' => null, 'reviewed_at' => null];
        } elseif ($doc->status === 'draft') {
            $upd += ['status' => 'sent', 'sent_at' => now()];
        }
        DB::table('ra_docs')->where('id', $doc->id)->update($upd);
        $doc = $this->find($c, $doc->id);
        $label = $doc->title.($doc->subtitle ? ' — '.$doc->subtitle : '');
        $sent = 0;
        $failed = [];
        $pdf = null;
        foreach (array_filter([$sup]) as $s) {
            $this->recipient($c, $doc, 'supervisor', $s);
            AppNotification::send($c->id, [$s->id], 'activite', 'Rapport à valider : '.$doc->title, $u->name.' — '.$label, 'activite', 'doc:'.$doc->id, $u->id);
            $this->notifyMail($c, $s, $doc, $u, 'Rapport à valider — '.$label, $u->name.' vous a envoyé un rapport à valider'.($message ? ' : « '.$message.' »' : '.'));
            $sent++;
        }
        foreach ($users as $x) {
            $this->recipient($c, $doc, 'user', $x);
            AppNotification::send($c->id, [$x->id], 'activite', 'Rapport reçu : '.$doc->title, $u->name.' — '.$label.($message ? ' · '.$message : ''), 'activite', 'doc:'.$doc->id, $u->id);
            $sent++;
        }
        foreach ($emails as $e) {
            $bytes = $format === 'word' ? $this->word($c, $doc) : ($pdf ??= $this->pdf($c, $doc));
            $name = Str::slug(Str::limit($label, 80, '')).($format === 'word' ? '.doc' : '.pdf');
            $e2 = fn ($s) => htmlspecialchars((string) $s, ENT_QUOTES, 'UTF-8');
            $text = 'Bonjour,'."\n\n".($message ?: 'Veuillez trouver ci-joint notre rapport : '.$label.'.')."\n\n".$u->name."\n".$c->name;
            $html = '<div style="font-family:Arial,sans-serif;font-size:14px;color:#1d2433;line-height:1.5"><p>Bonjour,</p><p>'.nl2br($e2($message ?: 'Veuillez trouver ci-joint notre rapport : '.$label.'.')).'</p>'
                .'<p>'.$e2($u->name).'<br><span style="color:#777">'.$e2($c->name).'</span></p></div>';
            $mime = $format === 'word' ? 'application/msword' : 'application/pdf';
            [$ok, $err] = $this->mailOut($c, $u, $e, $label, $html, $text, $name, $bytes, $mime);
            DB::table('ra_doc_recipients')->insert(['doc_id' => $doc->id, 'company_id' => $c->id, 'kind' => 'email', 'email' => $e, 'name' => $e, 'format' => $format,
                'sent_at' => $ok ? now() : null, 'error' => $ok ? null : Str::limit($err, 290, ''), 'created_at' => now(), 'updated_at' => now()]);
            $ok ? $sent++ : $failed[] = $e;
        }

        return ['doc' => $doc, 'sent' => $sent, 'failed' => $failed];
    }

    /**
     * E-mail vers une adresse extérieure : messagerie de la société (Paramètres › Canaux d'envoi), sinon serveur d'e-mail
     * de l'installation ; réponse à l'auteur du rapport.
     *
     * @return array{0: bool, 1: ?string}
     */
    protected function mailOut(Company $c, User $u, string $to, string $subject, string $html, string $text, string $file, string $bytes, string $mime): array
    {
        try {
            $r = $this->messaging->send($c, 'email', new Message($to, $subject, $html, $text, [['name' => $file, 'data' => $bytes, 'mime' => $mime]], null, [], $u->email ?: null), 'activite', $u->id);

            return [$r->ok, $r->ok ? null : ($r->error ?: 'Envoi refusé par le serveur d\'e-mail.')];
        } catch (\Throwable $ex) {
            try {
                \Illuminate\Support\Facades\Mail::html($html, function ($m) use ($to, $subject, $file, $bytes, $mime, $u) {
                    $m->to($to)->subject($subject)->attachData($bytes, $file, ['mime' => $mime]);
                    if ($u->email) {
                        $m->replyTo($u->email, $u->name);
                    }
                });

                return [true, null];
            } catch (\Throwable $ex2) {
                return [false, 'Envoi impossible : '.Str::limit($ex2->getMessage(), 200, '').' — configurez l\'e-mail dans Paramètres › Canaux d\'envoi.'];
            }
        }
    }

    protected function recipient(Company $c, object $doc, string $kind, User $x): void
    {
        $ex = DB::table('ra_doc_recipients')->where('doc_id', $doc->id)->where('user_id', $x->id)->first();
        if ($ex) {
            DB::table('ra_doc_recipients')->where('id', $ex->id)->update(['kind' => $kind === 'supervisor' ? 'supervisor' : $ex->kind, 'sent_at' => now(), 'read_at' => null, 'updated_at' => now()]);

            return;
        }
        DB::table('ra_doc_recipients')->insert(['doc_id' => $doc->id, 'company_id' => $c->id, 'kind' => $kind, 'user_id' => $x->id, 'name' => $x->name,
            'sent_at' => now(), 'created_at' => now(), 'updated_at' => now()]);
    }

    protected function notifyMail(Company $c, User $to, object $doc, User $author, string $subject, string $text): void
    {
        if (! $to->email) {
            return;
        }
        $e = fn ($s) => htmlspecialchars((string) $s, ENT_QUOTES, 'UTF-8');
        $html = '<div style="font-family:Arial,sans-serif;font-size:14px;color:#1d2433"><p>Bonjour '.$e($to->name).',</p><p>'.$e($text).'</p>'
            .'<p><a href="'.$e(url('/app/?ecran=activite')).'" style="display:inline-block;background:#1f6feb;color:#fff;padding:10px 18px;border-radius:8px;text-decoration:none">Ouvrir Yomara ERP</a></p><p style="color:#888">'.$e($c->name).'</p></div>';
        rescue(fn () => $this->messaging->send($c, 'email', new Message($to->email, $subject, $html, $text,
            [['name' => Str::slug(Str::limit($doc->title, 60, '')).'.pdf', 'data' => $this->pdf($c, $doc), 'mime' => 'application/pdf']], $to->name), 'activite'), null, false);
    }

    public function markRead(object $doc, User $u): void
    {
        DB::table('ra_doc_recipients')->where('doc_id', $doc->id)->where('user_id', $u->id)->whereNull('read_at')->update(['read_at' => now(), 'updated_at' => now()]);
    }

    public function review(Company $c, User $u, int $id, string $decision, ?string $comment): object
    {
        $doc = $this->find($c, $id);
        if ((int) $doc->supervisor_id !== $u->id && ! $u->hasPermission('activite.view_all')) {
            throw new \DomainException('Seul le supérieur destinataire valide ce rapport.');
        }
        if ($doc->status !== 'sent' || ! $doc->supervisor_id) {
            throw new \DomainException('Ce rapport n\'attend pas de validation.');
        }
        if ($decision === 'returned' && ! trim((string) $comment)) {
            throw new \DomainException('Indiquez ce qu\'il faut compléter.');
        }
        DB::table('ra_docs')->where('id', $doc->id)->update(['status' => $decision, 'reviewed_by' => $u->id, 'reviewed_at' => now(), 'review_comment' => $comment, 'updated_at' => now()]);
        AppNotification::send($c->id, [$doc->user_id], 'activite', $decision === 'approved' ? 'Rapport validé : '.$doc->title : 'Rapport à compléter : '.$doc->title,
            $u->name.($comment ? ' : '.$comment : '.'), 'activite', 'doc:'.$doc->id, $u->id);

        return $this->find($c, $doc->id);
    }

    // ------------------------------------------------------------------ PDF / Word

    /** Texte avec **gras** → HTML échappé. */
    public static function inline(string $s): string
    {
        $h = htmlspecialchars($s, ENT_QUOTES, 'UTF-8');
        $h = preg_replace('/\*\*(.+?)\*\*/s', '<b>$1</b>', $h);

        return nl2br($h);
    }

    /** Image du rapport : fichier local quand elle est hébergée ici (le PDF ne télécharge rien). */
    protected function imageSrc(string $url, bool $word): string
    {
        if (! $word && preg_match('#/mailbox/media/([A-Za-z0-9]{32}\.(png|jpg|gif|webp))$#', $url, $m) && ($p = \App\Modules\Mailbox\Media::path($m[1]))) {
            return $p;
        }

        return $url;
    }

    public function html(Company $c, object $doc, bool $word): string
    {
        $e = fn ($s) => htmlspecialchars((string) $s, ENT_QUOTES, 'UTF-8');
        $accent = '#1f2a44';
        $blue = '#1f6feb';
        $author = User::withoutGlobalScopes()->find($doc->user_id);
        $h = '<table width="100%" cellpadding="0"><tr><td width="55%"><b style="font-size:11pt">'.$e($c->name).'</b></td>'
            .'<td width="45%" align="right" style="color:#666;font-size:8.5pt">'.$e($author?->name).($doc->sent_at ? ' · '.$e(Carbon::parse($doc->sent_at)->format('d/m/Y')) : '').'</td></tr></table>'
            .'<p align="center" style="font-size:18pt;color:'.$accent.'"><b>'.$e($doc->title).'</b></p>';
        if ($doc->subtitle) {
            $h .= '<p align="center" style="font-size:11pt;color:#555"><i>'.$e($doc->subtitle).'</i></p>';
        }
        $h .= '<br>';
        foreach (json_decode((string) $doc->blocks, true) ?: [] as $b) {
            switch ($b['type']) {
                case 'heading':
                    $size = [1 => '12.5pt', 2 => '11pt', 3 => '10pt'][$b['level'] ?? 1] ?? '12.5pt';
                    $h .= '<p style="font-size:'.$size.';color:'.$blue.';border-bottom:0.5px solid #cfd6e4"><b>'.$e($b['text']).'</b></p>';
                    break;
                case 'paragraph':
                    if (trim($b['text']) !== '') {
                        $h .= '<p style="line-height:1.4">'.self::inline($b['text']).'</p>';
                    }
                    break;
                case 'bullets':
                case 'numbered':
                    $items = array_filter($b['items'] ?? [], fn ($i) => trim($i) !== '');
                    if ($items) {
                        $tag = $b['type'] === 'numbered' ? 'ol' : 'ul';
                        $h .= '<'.$tag.'>'.implode('', array_map(fn ($i) => '<li>'.self::inline($i).'</li>', $items)).'</'.$tag.'>';
                    }
                    break;
                case 'table':
                    $n = count($b['columns']);
                    $w = $n ? floor(100 / $n) : 100;
                    $h .= '<table width="100%" cellpadding="5" border="0.3" style="border-collapse:collapse;border:0.3px solid #cfd6e4"><tr bgcolor="'.$accent.'" style="color:#ffffff;font-weight:bold">';
                    foreach ($b['columns'] as $col) {
                        $h .= '<td width="'.$w.'%">'.$e($col).'</td>';
                    }
                    $h .= '</tr>';
                    foreach ($b['rows'] as $i => $row) {
                        if (! array_filter($row, fn ($v) => trim((string) $v) !== '')) {
                            continue;
                        }
                        $h .= '<tr'.($i % 2 ? ' bgcolor="#f4f6fa"' : '').'>';
                        foreach ($row as $j => $cell) {
                            $h .= '<td width="'.$w.'%">'.($j === 0 && ! empty($b['bold_first']) ? '<b>'.self::inline($cell).'</b>' : self::inline($cell)).'</td>';
                        }
                        $h .= '</tr>';
                    }
                    $h .= '</table><br>';
                    break;
                case 'image':
                    $h .= '<p align="center"><img src="'.$e($this->imageSrc($b['url'], $word)).'" style="max-width:100%" width="'.($word ? '560' : '480').'">'
                        .(($b['caption'] ?? '') !== '' ? '<br><i style="color:#666;font-size:8.5pt">'.$e($b['caption']).'</i>' : '').'</p>';
                    break;
                case 'divider':
                    $h .= '<hr style="color:#cfd6e4">';
                    break;
            }
        }
        if ($doc->review_comment) {
            $h .= '<br><p style="color:'.$blue.'"><b>Avis du supérieur</b></p><p>'.nl2br($e($doc->review_comment)).'</p>';
        }

        return $h;
    }

    public function pdf(Company $c, object $doc): string
    {
        $pdf = new \TCPDF('P', 'mm', 'A4', true, 'UTF-8');
        $pdf->SetCreator('Yomara ERP');
        $pdf->SetTitle($doc->title);
        $pdf->setPrintHeader(false);
        $pdf->setFooterFont(['dejavusans', '', 7]);
        $pdf->SetMargins(16, 15, 16);
        $pdf->SetAutoPageBreak(true, 18);
        $pdf->AddPage();
        $pdf->SetFont('dejavusans', '', 9.5);
        $pdf->writeHTML(\App\Support\PdfHtml::safe($this->html($c, $doc, false)), true, false, true, false, '');

        return $pdf->Output('', 'S');
    }

    public function word(Company $c, object $doc): string
    {
        return '<html xmlns:o="urn:schemas-microsoft-com:office:office" xmlns:w="urn:schemas-microsoft-com:office:word" xmlns="http://www.w3.org/TR/REC-html40"><head><meta charset="utf-8"><title>'
            .htmlspecialchars($doc->title).'</title><!--[if gte mso 9]><xml><w:WordDocument><w:View>Print</w:View><w:Zoom>100</w:Zoom></w:WordDocument></xml><![endif]-->'
            .'<style>body{font-family:Calibri,Arial,sans-serif;font-size:11pt} td{font-size:10pt;vertical-align:top} @page{size:21cm 29.7cm;margin:1.8cm}</style></head><body>'
            .$this->html($c, $doc, true).'</body></html>';
    }

    // ------------------------------------------------------------------ modèles

    public function templates(Company $c, User $u): array
    {
        $b = self::builtinTemplate();
        $rows = DB::table('ra_templates')->where('company_id', $c->id)->where(fn ($w) => $w->where('shared', true)->orWhere('user_id', $u->id))->orderBy('name')->get();

        return array_merge(
            [['id' => 'builtin', 'name' => $b['name'], 'title' => $b['title'], 'subtitle' => $b['subtitle'], 'blocks' => $b['blocks'], 'builtin' => true, 'shared' => true, 'mine' => false]],
            $rows->map(fn ($t) => ['id' => $t->id, 'name' => $t->name, 'title' => $t->title, 'subtitle' => $t->subtitle, 'blocks' => json_decode((string) $t->blocks, true) ?: [],
                'builtin' => false, 'shared' => (bool) $t->shared, 'mine' => (int) $t->user_id === $u->id])->all(),
        );
    }

    public function saveTemplate(Company $c, User $u, ?int $id, array $d): void
    {
        $data = ['name' => Str::limit(trim($d['name']), 160, ''), 'title' => $d['title'] ?? null, 'subtitle' => $d['subtitle'] ?? null,
            'blocks' => json_encode(self::clean((array) ($d['blocks'] ?? [])), JSON_UNESCAPED_UNICODE), 'shared' => (bool) ($d['shared'] ?? true), 'updated_at' => now()];
        if ($id) {
            $t = DB::table('ra_templates')->where('company_id', $c->id)->where('id', $id)->first() ?: throw new \DomainException('Modèle introuvable.');
            if ((int) $t->user_id !== $u->id && ! $u->hasPermission('activite.view_all')) {
                throw new \DomainException('Seul l\'auteur du modèle le modifie.');
            }
            DB::table('ra_templates')->where('id', $id)->update($data);

            return;
        }
        DB::table('ra_templates')->insert($data + ['company_id' => $c->id, 'user_id' => $u->id, 'created_at' => now()]);
    }

    public function deleteTemplate(Company $c, User $u, int $id): void
    {
        $t = DB::table('ra_templates')->where('company_id', $c->id)->where('id', $id)->first() ?: throw new \DomainException('Modèle introuvable.');
        if ((int) $t->user_id !== $u->id && ! $u->hasPermission('activite.view_all')) {
            throw new \DomainException('Seul l\'auteur du modèle le supprime.');
        }
        DB::table('ra_templates')->where('id', $id)->delete();
    }
}
