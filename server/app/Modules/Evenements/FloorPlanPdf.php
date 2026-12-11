<?php

namespace App\Modules\Evenements;

use App\Modules\Evenements\Models\Event;
use App\Modules\Evenements\Models\PlanItem;

/** Plan de masse imprimable : un espace par page (plan réel en fond, stands, éléments), légende, puis liste des stands. */
class FloorPlanPdf
{
    public const ITEM_COLORS = [
        'entree' => '#12A150', 'sortie' => '#D93025', 'scene' => '#0B1B3A', 'toilettes' => '#0FA3B1', 'restauration' => '#FF7A00', 'accueil' => '#1F6FEB',
        'parking' => '#5B6B85', 'allee' => '#E3E8F1', 'mur' => '#2B2B2B', 'pilier' => '#5B6B85', 'secours' => '#D93025', 'salle' => '#8E44AD', 'texte' => '#FFFFFF', 'zone' => '#FFC531',
    ];

    protected static function rgb(?string $hex, string $fallback = '#1F6FEB'): array
    {
        $h = ltrim(preg_match('/^#[0-9A-Fa-f]{6}$/', (string) $hex) ? $hex : $fallback, '#');

        return [hexdec(substr($h, 0, 2)), hexdec(substr($h, 2, 2)), hexdec(substr($h, 4, 2))];
    }

    protected static function light(array $c): bool
    {
        return (0.299 * $c[0] + 0.587 * $c[1] + 0.114 * $c[2]) > 160;
    }

    /** Chemin local d'une image du disque public (fond de plan, logo). */
    protected static function localPath(?string $url): ?string
    {
        if (! $url) {
            return null;
        }
        $base = rtrim(\Illuminate\Support\Facades\Storage::disk('public')->url(''), '/');
        $rel = ltrim(strtok(str_replace($base, '', $url), '?'), '/');
        $p = \Illuminate\Support\Facades\Storage::disk('public')->path($rel);

        return is_file($p) ? $p : null;
    }

    public function render(Event $e, array $plan, string $format = 'A3', ?string $hallId = null, bool $names = true): string
    {
        $pdf = new \TCPDF('L', 'mm', $format, true, 'UTF-8');
        $pdf->SetCreator(config('erp.name'));
        $pdf->SetTitle('Plan de masse — '.$e->name);
        $pdf->setPrintHeader(false);
        $pdf->setPrintFooter(false);
        $pdf->SetMargins(10, 10, 10);
        $pdf->SetAutoPageBreak(false);
        $cats = collect($plan['categories'] ?? [])->keyBy('name');
        $halls = array_values(array_filter($plan['halls'], fn ($h) => ! $hallId || $h['id'] === $hallId));
        $dates = $e->start_date->format('d/m/Y').($e->end_date->ne($e->start_date) ? ' au '.$e->end_date->format('d/m/Y') : '').($e->venue ? ' · '.$e->venue : '');

        foreach ($halls as $h) {
            $pdf->AddPage();
            $pw = $pdf->getPageWidth();
            $ph = $pdf->getPageHeight();
            $pdf->SetFont('helvetica', 'B', 16);
            $pdf->SetTextColor(11, 27, 58);
            $pdf->SetXY(10, 8);
            $pdf->Cell($pw - 20, 8, $e->name.(count($halls) > 1 || $h['id'] ? ' — '.$h['name'] : ''), 0, 1);
            $pdf->SetFont('helvetica', '', 9);
            $pdf->SetTextColor(91, 107, 133);
            $pdf->SetX(10);
            $pdf->Cell($pw - 20, 5, $dates.' · '.$h['width'].' × '.$h['height'].' m', 0, 1);

            // Zone du plan : à gauche, légende à droite
            $legendW = 58;
            $areaX = 10;
            $areaY = 24;
            $areaW = $pw - 20 - $legendW - 6;
            $areaH = $ph - $areaY - 10;
            $k = min($areaW / max(1, $h['width']), $areaH / max(1, $h['height']));
            $ox = $areaX + ($areaW - $h['width'] * $k) / 2;
            $oy = $areaY;
            $pdf->SetDrawColor(195, 202, 214);
            $pdf->SetFillColor(250, 251, 253);
            $pdf->Rect($ox, $oy, $h['width'] * $k, $h['height'] * $k, 'DF');
            if ($bg = self::localPath($h['bg_url'] ?? null)) {
                $pdf->Image($bg, $ox, $oy, $h['width'] * $k, $h['height'] * $k, '', '', '', true, 200);
            }

            $draw = function (array $o, array $fill, string $label, ?string $sub = null) use ($pdf, $ox, $oy, $k) {
                $x = $ox + $o['x'] * $k;
                $y = $oy + $o['y'] * $k;
                $w = $o['w'] * $k;
                $hh = $o['h'] * $k;
                $pdf->StartTransform();
                if (! empty($o['rotation'])) {
                    $pdf->Rotate(-$o['rotation'], $x + $w / 2, $y + $hh / 2);
                }
                $pdf->SetFillColor(...$fill);
                $pdf->SetDrawColor(255, 255, 255);
                $pdf->SetLineWidth(0.2);
                $pdf->Rect($x, $y, $w, $hh, 'DF');
                $txt = self::light($fill) ? [11, 27, 58] : [255, 255, 255];
                $pdf->SetTextColor(...$txt);
                $size = max(3, min(9, min($w, $hh) * 1.6));
                $pdf->SetFont('helvetica', 'B', $size);
                $pdf->SetXY($x, $y + max(0, ($hh - ($sub ? 2.2 : 1) * $size * 0.42) / 2));
                $pdf->Cell($w, $size * 0.42, $label, 0, 1, 'C', false, '', 1);
                if ($sub) {
                    $pdf->SetFont('helvetica', '', max(2.5, $size * 0.75));
                    $pdf->SetX($x);
                    $pdf->Cell($w, $size * 0.38, $sub, 0, 1, 'C', false, '', 1);
                }
                $pdf->StopTransform();
            };
            foreach ($h['items'] as $i) {
                $c = self::rgb($i['color'] ?? null, self::ITEM_COLORS[$i['kind']] ?? '#FFC531');
                if ($i['kind'] === 'texte') {
                    $pdf->SetTextColor(11, 27, 58);
                    $pdf->SetFont('helvetica', 'B', max(4, min(14, $i['h'] * $k * 1.8)));
                    $pdf->SetXY($ox + $i['x'] * $k, $oy + $i['y'] * $k);
                    $pdf->Cell($i['w'] * $k, $i['h'] * $k, $i['label'], 0, 0, 'C', false, '', 1);

                    continue;
                }
                $draw($i, $c, $i['kind'] === 'allee' || $i['kind'] === 'mur' || $i['kind'] === 'pilier' ? '' : (string) $i['label']);
            }
            foreach ($h['spaces'] as $s) {
                $c = self::rgb($s['color'] ?? ($cats[$s['category']]['color'] ?? null));
                $draw($s, $c, $s['code'], $names ? ($s['exhibitor'] ?? null) : null);
            }

            // Légende
            $lx = $pw - 10 - $legendW;
            $ly = $areaY;
            $pdf->SetTextColor(11, 27, 58);
            $pdf->SetFont('helvetica', 'B', 10);
            $pdf->SetXY($lx, $ly);
            $pdf->Cell($legendW, 6, 'Légende', 0, 1);
            $ly += 7;
            $pdf->SetFont('helvetica', '', 8);
            $used = collect($h['spaces'])->pluck('category')->filter()->unique();
            foreach ($cats->filter(fn ($c, $n) => $used->contains($n)) as $c) {
                $pdf->SetFillColor(...self::rgb($c['color'] ?? null));
                $pdf->Rect($lx, $ly + 0.8, 4, 4, 'F');
                $pdf->SetXY($lx + 6, $ly);
                $pdf->Cell($legendW - 6, 5.5, $c['name'], 0, 1, 'L', false, '', 1);
                $ly += 5.5;
            }
            foreach (collect($h['items'])->pluck('kind')->unique()->reject(fn ($kd) => $kd === 'texte') as $kd) {
                $pdf->SetFillColor(...self::rgb(self::ITEM_COLORS[$kd] ?? null));
                $pdf->SetDrawColor(195, 202, 214);
                $pdf->Rect($lx, $ly + 0.8, 4, 4, 'DF');
                $pdf->SetXY($lx + 6, $ly);
                $pdf->Cell($legendW - 6, 5.5, PlanItem::KINDS[$kd] ?? $kd, 0, 1);
                $ly += 5.5;
            }
            $pdf->SetXY($lx, $ly + 4);
            $pdf->SetFont('helvetica', '', 7.5);
            $pdf->SetTextColor(91, 107, 133);
            $pdf->MultiCell($legendW, 4, count($h['spaces']).' stand(s) · '.collect($h['spaces'])->where('state', '!=', 'free')->where('state', '!=', 'blocked')->count().' réservé(s)', 0, 'L');
        }

        // Liste des stands et exposants
        $rows = collect($halls)->flatMap(fn ($h) => collect($h['spaces'])->map(fn ($s) => $s + ['hall' => $h['name']]))->sortBy('code', SORT_NATURAL)->values();
        if ($rows->isNotEmpty()) {
            $pdf->AddPage();
            $pdf->SetFont('helvetica', 'B', 14);
            $pdf->SetTextColor(11, 27, 58);
            $pdf->SetXY(10, 10);
            $pdf->Cell(0, 8, 'Stands et exposants — '.$e->name, 0, 1);
            $pdf->SetFont('helvetica', '', 8.5);
            $cols = max(1, (int) floor(($pdf->getPageWidth() - 20) / 95));
            $colW = ($pdf->getPageWidth() - 20) / $cols;
            $perCol = (int) floor(($pdf->getPageHeight() - 30) / 5.2);
            foreach ($rows as $n => $s) {
                if ($n > 0 && $n % ($perCol * $cols) === 0) {
                    $pdf->AddPage();
                }
                $i = $n % ($perCol * $cols);
                $x = 10 + intdiv($i, $perCol) * $colW;
                $y = 22 + ($i % $perCol) * 5.2;
                $pdf->SetFillColor(...self::rgb($s['color'] ?? ($cats[$s['category']]['color'] ?? null)));
                $pdf->Rect($x, $y + 1, 3, 3, 'F');
                $pdf->SetXY($x + 5, $y);
                $pdf->SetFont('helvetica', 'B', 8.5);
                $pdf->Cell(16, 5, $s['code'], 0, 0);
                $pdf->SetFont('helvetica', '', 8.5);
                $state = ['free' => 'Libre', 'blocked' => '—', 'option' => 'Option'][$s['state']] ?? null;
                $pdf->Cell($colW - 22, 5, ($s['exhibitor'] ?: ($state ?? 'Réservé')).(count($halls) > 1 ? ' · '.$s['hall'] : ''), 0, 0, 'L', false, '', 1);
            }
        }

        return $pdf->Output('', 'S');
    }
}
