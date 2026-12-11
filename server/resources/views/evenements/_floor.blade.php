{{-- Plan de masse d'un espace en SVG (mètres). $hall : espace de EventService::floorPlan ; $mode : book (choix des stands libres) ou visit (visiteurs). --}}
@php
  $K = 20; // pixels par mètre (le SVG s'adapte à la largeur)
  $icons = ['entree' => '⬇', 'sortie' => '🚪', 'scene' => '🎤', 'toilettes' => 'WC', 'restauration' => '🍽', 'accueil' => 'ℹ', 'parking' => 'P', 'secours' => '✚', 'salle' => '', 'zone' => '', 'allee' => '', 'mur' => '', 'pilier' => '', 'texte' => ''];
  $itemColors = \App\Modules\Evenements\FloorPlanPdf::ITEM_COLORS;
  $lightOf = function ($hex) { $h = ltrim($hex ?: '#1F6FEB', '#'); if (strlen($h) !== 6) return false; return (0.299 * hexdec(substr($h, 0, 2)) + 0.587 * hexdec(substr($h, 2, 2)) + 0.114 * hexdec(substr($h, 4, 2))) > 160; };
@endphp
<svg class="floor" viewBox="0 0 {{ $hall['width'] * $K }} {{ $hall['height'] * $K }}" role="img" aria-label="Plan {{ $hall['name'] }}" data-hall="{{ $hall['id'] ?? 'main' }}">
  <rect x="0" y="0" width="{{ $hall['width'] * $K }}" height="{{ $hall['height'] * $K }}" fill="#F4F6FB"/>
  @if($hall['bg_url'])<image href="{{ $hall['bg_url'] }}" x="0" y="0" width="{{ $hall['width'] * $K }}" height="{{ $hall['height'] * $K }}" preserveAspectRatio="none"/>@endif
  @foreach($hall['items'] as $i)
    @php
      $c = $i['color'] ?: ($itemColors[$i['kind']] ?? '#FFC531');
      [$x, $y, $w, $h] = [$i['x'] * $K, $i['y'] * $K, $i['w'] * $K, $i['h'] * $K];
      $fs = max(8, min(28, min($w, $h) * .32));
    @endphp
    <g class="it" transform="rotate({{ $i['rotation'] }} {{ $x + $w / 2 }} {{ $y + $h / 2 }})">
      @if($i['kind'] === 'texte')
        <text x="{{ $x + $w / 2 }}" y="{{ $y + $h / 2 + $fs * .35 }}" text-anchor="middle" font-size="{{ $fs }}" font-weight="800" fill="{{ $i['color'] ?: '#0B1B3A' }}">{{ $i['label'] }}</text>
      @else
        <rect x="{{ $x }}" y="{{ $y }}" width="{{ $w }}" height="{{ $h }}" fill="{{ $c }}" fill-opacity="{{ in_array($i['kind'], ['zone', 'salle', 'allee'], true) ? .55 : .95 }}" rx="3"/>
        @if(! in_array($i['kind'], ['mur', 'pilier', 'allee'], true))
          <text x="{{ $x + $w / 2 }}" y="{{ $y + $h / 2 + $fs * .35 }}" text-anchor="middle" font-size="{{ $fs }}" font-weight="700" fill="{{ $lightOf($c) ? '#0B1B3A' : '#fff' }}">{{ trim(($icons[$i['kind']] ?? '').' '.($i['kind'] === 'toilettes' || $i['kind'] === 'parking' ? '' : $i['label'])) }}</text>
        @endif
      @endif
    </g>
  @endforeach
  @foreach($hall['spaces'] as $s)
    @php
      $free = $s['state'] === 'free';
      $c = $mode === 'book' ? ($free ? ($s['color'] ?: '#1F6FEB') : '#C3CAD6') : ($s['state'] === 'blocked' ? '#C3CAD6' : ($s['color'] ?: '#1F6FEB'));
      [$x, $y, $w, $h] = [$s['x'] * $K, $s['y'] * $K, $s['w'] * $K, $s['h'] * $K];
      $fs = max(7, min(22, min($w, $h) * .28));
      $name = $mode === 'visit' ? $s['exhibitor'] : null;
    @endphp
    <g class="sp {{ $mode === 'book' && $free ? 'free' : '' }}" data-id="{{ $s['id'] }}" data-code="{{ mb_strtolower($s['code']) }}" data-name="{{ mb_strtolower((string) $name) }}" data-display="{{ $name }}" transform="rotate({{ $s['rotation'] }} {{ $x + $w / 2 }} {{ $y + $h / 2 }})">
      <title>{{ $s['code'] }}{{ $name ? ' — '.$name : '' }}{{ $s['category'] ? ' — '.$s['category'] : '' }}{{ $s['area'] ? ' — '.rtrim(rtrim(number_format($s['area'], 2, ',', ''), '0'), ',').' m²' : '' }}{{ $mode === 'book' ? ($free ? '' : ' — indisponible') : '' }}</title>
      <rect x="{{ $x + 1 }}" y="{{ $y + 1 }}" width="{{ max(1, $w - 2) }}" height="{{ max(1, $h - 2) }}" fill="{{ $c }}" rx="3"/>
      <text x="{{ $x + $w / 2 }}" y="{{ $y + $h / 2 + ($name ? -$fs * .15 : $fs * .35) }}" text-anchor="middle" font-size="{{ $fs }}" font-weight="800" fill="{{ $lightOf($c) ? '#0B1B3A' : '#fff' }}">{{ $s['code'] }}</text>
      @if($name)<text x="{{ $x + $w / 2 }}" y="{{ $y + $h / 2 + $fs * .85 }}" text-anchor="middle" font-size="{{ $fs * .62 }}" fill="{{ $lightOf($c) ? '#0B1B3A' : '#fff' }}">{{ \Illuminate\Support\Str::limit($name, max(6, (int) ($w / ($fs * .4))), '…') }}</text>@endif
    </g>
  @endforeach
</svg>
