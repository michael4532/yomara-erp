<?php

namespace App\Modules\Whatsapp;

use Illuminate\Support\Carbon;

/**
 * Discussion exportée depuis le téléphone (WhatsApp › Plus › Exporter la discussion) : fichier .txt,
 * ou .zip avec les photos, vidéos, notes vocales et documents. Formats Android et iPhone, français et anglais.
 */
class ChatExport
{
    /** @var array<int, array{at: Carbon, sender: string, body: string, file: ?string}> */
    public array $messages = [];

    /** @var array<string, string> nom du fichier → contenu (pièces jointes de l'archive) */
    public array $files = [];

    public static function fromUpload(string $path, string $name): self
    {
        $x = new self;
        $text = null;
        if (str_ends_with(strtolower($name), '.zip')) {
            $zip = new \ZipArchive;
            if ($zip->open($path) !== true) {
                throw new \DomainException('Archive illisible : exportez de nouveau la discussion depuis WhatsApp.');
            }
            $index = [];
            for ($i = 0; $i < $zip->numFiles; $i++) {
                $st = $zip->statIndex($i);
                $base = basename((string) $st['name']);
                if ($base === '' || str_ends_with((string) $st['name'], '/') || str_starts_with($base, '.')) {
                    continue;
                }
                if (str_ends_with(strtolower($base), '.txt') && (int) $st['size'] <= 30 * 1048576 && ($text === null || str_contains(strtolower($base), 'whatsapp') || $base === '_chat.txt')) {
                    $text = (string) $zip->getFromIndex($i);

                    continue;
                }
                $index[$base] = [$i, (int) $st['size']];
            }
            if ($text === null) {
                $zip->close();
                throw new \DomainException('Aucune discussion (.txt) dans l\'archive.');
            }
            $x->parse($text);
            // Seuls les fichiers cités dans la discussion sont lus (25 Mo chacun, 150 Mo en tout)
            $total = 0;
            foreach (array_unique(array_filter(array_column($x->messages, 'file'))) as $f) {
                if (! isset($index[$f]) || $index[$f][1] > 25 * 1048576 || ($total += $index[$f][1]) > 150 * 1048576) {
                    continue;
                }
                $bytes = $zip->getFromIndex($index[$f][0], 25 * 1048576);
                if ($bytes !== false) {
                    $x->files[$f] = $bytes;
                }
            }
            $zip->close();

            return $x;
        }
        if (filesize($path) > 30 * 1048576) {
            throw new \DomainException('Fichier trop volumineux pour une discussion exportée.');
        }
        $text = (string) file_get_contents($path);
        $x->parse($text);

        return $x;
    }

    public function parse(string $text): void
    {
        $text = str_replace(["\r\n", "\r", "\u{FEFF}"], ["\n", "\n", ''], $text);
        $lines = explode("\n", $text);
        $re = '/^[\x{200E}\x{200F}\s]*\[?(\d{1,2})[\/.\-](\d{1,2})[\/.\-](\d{2,4}),?\s*(?:à\s*)?(\d{1,2})[:h.](\d{2})(?:[:.](\d{2}))?\s*([AaPp]\.?\s?[Mm]\.?)?\]?\s*(?:[-–]\s*)?(.*)$/u';
        $raw = [];
        $dayFirst = null;
        foreach ($lines as $line) {
            if (preg_match($re, $line, $m)) {
                $raw[] = ['d' => (int) $m[1], 'mo' => (int) $m[2], 'y' => (int) $m[3], 'h' => (int) $m[4], 'i' => (int) $m[5], 's' => (int) ($m[6] ?: 0), 'ap' => strtolower(preg_replace('/[^APap]/', '', $m[7] ?? '')), 'rest' => $m[8]];
                if ((int) $m[1] > 12) {
                    $dayFirst = true;
                } elseif ((int) $m[2] > 12 && $dayFirst === null) {
                    $dayFirst = false;
                }
            } elseif ($raw && trim($line) !== '') {
                $raw[count($raw) - 1]['rest'] .= "\n".$line; // message sur plusieurs lignes
            }
        }
        $dayFirst ??= true; // format français par défaut
        foreach ($raw as $r) {
            // « Nom : message » ; sans « : », c'est un message système (chiffrement, ajout au groupe…)
            if (! preg_match('/^([^:\n]{1,80}?):\s(.*)$/su', $r['rest'], $p)) {
                continue;
            }
            [$d, $mo] = $dayFirst ? [$r['d'], $r['mo']] : [$r['mo'], $r['d']];
            $y = $r['y'] < 100 ? 2000 + $r['y'] : $r['y'];
            $h = $r['h'];
            if ($r['ap'] === 'p' && $h < 12) {
                $h += 12;
            } elseif ($r['ap'] === 'a' && $h === 12) {
                $h = 0;
            }
            if (! checkdate($mo, $d, $y)) {
                continue;
            }
            $body = trim(preg_replace('/[\x{200E}\x{200F}]/u', '', $p[2]));
            $file = null;
            // Pièce jointe : « IMG-2026….jpg (fichier joint) », « <pièce jointe : …> », « <attached: …> »
            if (preg_match('/<(?:pi[eè]ce jointe|attached|anexo|allegato)\s*:\s*([^>]+)>/iu', $body, $f) || preg_match('/^(\S+\.[A-Za-z0-9]{2,5})\s*\((?:fichier joint|file attached|archivo adjunto)\)/iu', $body, $f)) {
                $file = trim($f[1]);
                $body = trim(str_replace($f[0], '', $body));
            } elseif (preg_match('/^<?(?:M[ée]dias? omis|Media omitted|image absente|vidéo absente|audio omis|<Médias omis>)>?$/iu', $body)) {
                $body = '[média non exporté]';
            }
            if ($body === '' && $file === null) {
                continue;
            }
            $this->messages[] = ['at' => Carbon::create($y, $mo, $d, $h, $r['i'], $r['s'], config('app.timezone')), 'sender' => trim(preg_replace('/[\x{200E}\x{200F}\x{202A}-\x{202E}]/u', '', $p[1])), 'body' => $body, 'file' => $file];
        }
    }

    /** Participants avec leur nombre de messages, du plus actif au moins actif. */
    public function senders(): array
    {
        $n = [];
        foreach ($this->messages as $m) {
            $n[$m['sender']] = ($n[$m['sender']] ?? 0) + 1;
        }
        arsort($n);

        return collect($n)->map(fn ($c, $s) => ['name' => $s, 'count' => $c])->values()->all();
    }

    public static function typeFor(?string $file): string
    {
        $ext = strtolower(pathinfo((string) $file, PATHINFO_EXTENSION));

        return match (true) {
            $file === null => 'text',
            in_array($ext, ['jpg', 'jpeg', 'png', 'gif', 'webp'], true) => 'image',
            in_array($ext, ['mp4', '3gp', 'mov', 'webm'], true) => 'video',
            in_array($ext, ['opus', 'ogg', 'oga', 'mp3', 'm4a', 'aac', 'amr', 'wav'], true) => 'audio',
            $ext === 'webp' => 'sticker',
            default => 'document',
        };
    }

    public static function mimeFor(string $file): string
    {
        return match (strtolower(pathinfo($file, PATHINFO_EXTENSION))) {
            'jpg', 'jpeg' => 'image/jpeg', 'png' => 'image/png', 'gif' => 'image/gif', 'webp' => 'image/webp',
            'mp4' => 'video/mp4', '3gp' => 'video/3gpp', 'mov' => 'video/quicktime', 'webm' => 'video/webm',
            'opus', 'ogg', 'oga' => 'audio/ogg', 'mp3' => 'audio/mpeg', 'm4a' => 'audio/mp4', 'aac' => 'audio/aac', 'amr' => 'audio/amr', 'wav' => 'audio/wav',
            'pdf' => 'application/pdf', default => 'application/octet-stream',
        };
    }
}
