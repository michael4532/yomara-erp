<?php

namespace App\Modules\Fonds;

use OpenSpout\Reader\CSV\Options as CsvOptions;
use OpenSpout\Reader\CSV\Reader as CsvReader;
use OpenSpout\Reader\XLSX\Reader as XlsxReader;

/**
 * Lit un budget Excel « à la main » (ex. devis matériel et électricité) : blocs titrés, ligne d'en-tête
 * Désignation / Quantité / Prix unitaire / Total / Observation, lignes de total ignorées.
 * Renvoie des lignes d'appel de fonds avec leur section, leur nature et les prix à confirmer.
 */
class FundImport
{
    /** @return array{lines: array<int, array>, sections: array<int, string>, pending: int} */
    public static function parse(string $path, string $ext): array
    {
        $rows = self::rows($path, strtolower($ext));
        $lines = [];
        $section = null;
        $cols = null;
        $lastTitle = null;
        foreach ($rows as $row) {
            $texts = array_filter($row, fn ($v) => is_string($v) && trim($v) !== '');
            $nums = array_filter($row, fn ($v) => is_int($v) || is_float($v));
            $joined = mb_strtolower(implode(' ', $texts));
            // Ligne d'en-tête : « Quantité » et « Prix »
            if (preg_match('/quantit|qt[ée]/u', $joined) && preg_match('/prix|p\.?\s?u\b/u', $joined)) {
                $cols = self::columns($row);
                $label = $cols['desc'] !== null ? trim((string) ($row[$cols['desc']] ?? '')) : '';
                $section = $label !== '' && ! preg_match('/^(d[ée]signation|libell[ée]|description|article|mat[ée]riel)s?$/iu', $label) ? $label : $lastTitle;
                $lastTitle = null;

                continue;
            }
            if (preg_match('/total\s+g[ée]n[ée]ral|^\s*g[ée]n[ée]ral\b/u', $joined)) {
                $cols = null;

                continue;
            }
            // Titre de bloc : une seule cellule de texte, sans chiffre
            if (count($texts) === 1 && ! $nums) {
                $t = trim((string) reset($texts));
                if (! preg_match('/^(sous[- ]?)?total/iu', $t)) {
                    $lastTitle = $t;
                }

                continue;
            }
            if (! $cols || preg_match('/^\s*(sous[- ]?)?total/iu', (string) ($row[$cols['desc']] ?? ''))) {
                continue;
            }
            $desc = trim((string) ($row[$cols['desc']] ?? ''));
            if ($desc === '' || mb_strlen($desc) < 2) {
                continue;
            }
            $num = fn ($i) => $i === null ? null : self::number($row[$i] ?? null);
            $qty = $num($cols['qty']) ?? 1.0;
            $unit = $num($cols['unit']);
            $total = $num($cols['total']);
            if (($unit === null || $unit <= 0) && $total && $qty > 0) {
                $unit = round($total / $qty, 2);
            }
            $note = $cols['note'] !== null ? trim((string) ($row[$cols['note']] ?? '')) : '';
            $n = mb_strtolower($note);
            $nature = match (true) {
                (bool) preg_match('/locat/u', $n) || (bool) preg_match('/\(location\)/iu', $desc) => 'rental',
                (bool) preg_match('/acqui|achat/u', $n) => 'purchase',
                (bool) preg_match('/stock|disponible|existant/u', $n) => 'stock',
                default => null,
            };
            $pending = ! $unit || (bool) preg_match('/confirmer|non indiqu|à préciser|a preciser|manquant/u', $n);
            $lines[] = [
                'section' => $section ? mb_substr($section, 0, 120) : null,
                'type' => 'equipment', 'description' => mb_substr($desc, 0, 250), 'quantity' => $qty > 0 ? $qty : 1, 'unit_amount' => $unit ?: 0,
                'note' => $note !== '' ? mb_substr($note, 0, 250) : null, 'nature' => $nature, 'price_pending' => $pending,
            ];
            if (count($lines) >= 100) {
                break;
            }
        }

        return ['lines' => $lines, 'sections' => array_values(array_unique(array_filter(array_column($lines, 'section')))), 'pending' => count(array_filter($lines, fn ($l) => $l['price_pending']))];
    }

    /** Positions des colonnes d'après l'en-tête. */
    protected static function columns(array $row): array
    {
        $c = ['desc' => null, 'qty' => null, 'unit' => null, 'total' => null, 'note' => null];
        foreach ($row as $i => $v) {
            $t = mb_strtolower(trim((string) $v));
            if ($t === '') {
                continue;
            }
            if ($c['qty'] === null && preg_match('/quantit|^qt/u', $t)) {
                $c['qty'] = $i;
            } elseif ($c['unit'] === null && preg_match('/prix|^p\.?\s?u/u', $t)) {
                $c['unit'] = $i;
            } elseif ($c['total'] === null && preg_match('/total|montant/u', $t)) {
                $c['total'] = $i;
            } elseif ($c['note'] === null && preg_match('/observ|remarque|commentaire|note/u', $t)) {
                $c['note'] = $i;
            } elseif ($c['desc'] === null) {
                $c['desc'] = $i;
            }
        }
        // Désignation sans en-tête : la première colonne avant la quantité
        if ($c['desc'] === null || ($c['qty'] !== null && $c['desc'] > $c['qty'])) {
            $c['desc'] = 0;
        }

        return $c;
    }

    protected static function number($v): ?float
    {
        if (is_int($v) || is_float($v)) {
            return (float) $v;
        }
        $s = preg_replace('/[^\d,.\-]/u', '', str_replace(["\u{202F}", "\u{00A0}", ' '], '', (string) $v));
        if ($s === '' || $s === '-') {
            return null;
        }
        if (str_contains($s, ',') && ! str_contains($s, '.')) {
            $s = str_replace(',', '.', $s);
        }

        return is_numeric($s) ? (float) $s : null;
    }

    protected static function rows(string $path, string $ext): array
    {
        if (in_array($ext, ['csv', 'txt'], true)) {
            $raw = (string) file_get_contents($path);
            $raw = preg_replace('/^\xEF\xBB\xBF/', '', $raw);
            if (! mb_check_encoding($raw, 'UTF-8')) {
                $raw = mb_convert_encoding($raw, 'UTF-8', 'Windows-1252');
            }
            $first = strtok($raw, "\n");
            $delim = substr_count($first, ';') >= substr_count($first, ',') ? ';' : ',';
            $out = [];
            foreach (preg_split('/\r\n|\n|\r/', $raw) as $l) {
                if (trim($l) !== '') {
                    $out[] = array_map(fn ($x) => ($n = self::number($x)) !== null && preg_match('/^[\d\s\x{202F}\x{00A0},.\-]+$/u', trim($x)) ? $n : trim($x), str_getcsv($l, $delim));
                }
            }

            return $out;
        }
        $reader = new XlsxReader;
        $reader->open($path);
        $out = [];
        foreach ($reader->getSheetIterator() as $sheet) {
            foreach ($sheet->getRowIterator() as $row) {
                $vals = array_map(fn ($v) => $v instanceof \DateTimeInterface ? $v->format('d/m/Y') : (is_string($v) ? trim($v) : $v), $row->toArray());
                if (array_filter($vals, fn ($v) => $v !== null && $v !== '')) {
                    $out[] = $vals;
                }
                if (count($out) > 2000) {
                    break;
                }
            }
            break;
        }
        $reader->close();

        return $out;
    }
}
