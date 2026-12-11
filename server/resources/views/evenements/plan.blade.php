@extends('rdv.layout')
@section('title', 'Plan — '.$event->name)
@section('robots', 'index')
@section('footer', 'Plan de l\'événement')
@section('content')
<style>
  .hero .in, main { max-width:1200px; }
  .plan { background:#fff; border:1px solid var(--line); border-radius:16px; padding:8px; overflow:auto; touch-action:pan-x pan-y pinch-zoom; }
  .floor { display:block; width:100%; height:auto; min-width:560px; }
  .floor .sp rect { stroke:#fff; stroke-width:2; } .floor .sp { cursor:pointer; transition:opacity .15s; }
  .floor.searching .sp { opacity:.18; } .floor.searching .sp.hit { opacity:1; } .floor .sp.hit rect { stroke:#0B1B3A; stroke-width:5; }
  .tabs { display:flex; gap:6px; flex-wrap:wrap; margin-bottom:10px } .tabs button { padding:8px 14px; border-radius:20px; border:1px solid var(--line); background:#fff; font:inherit; font-weight:600; cursor:pointer }
  .tabs button.on { background:var(--night); color:#fff; border-color:var(--night) }
  .legend { display:flex; gap:12px; flex-wrap:wrap; margin:10px 2px 0; font-size:13px; color:var(--muted) } .legend i { display:inline-block; width:12px; height:12px; border-radius:3px; margin-right:5px; vertical-align:-1px }
  .found { margin:10px 0 0; font-size:14px } .found a { cursor:pointer }
</style>
<div class="card">
  <h2 style="margin-bottom:4px">{{ $event->name }}</h2>
  <div class="muted">{{ $event->start_date->format('d/m/Y') }}{{ $event->end_date->ne($event->start_date) ? ' au '.$event->end_date->format('d/m/Y') : '' }}{{ $event->venue ? ' · '.$event->venue : '' }}</div>
  <label for="q">Trouver un exposant ou un stand</label>
  <input id="q" type="search" placeholder="Nom de l'exposant ou numéro du stand (ex. A12)" autocomplete="off">
  <div class="found" id="found"></div>
</div>
@if(count($plan['halls']) > 1)
  <div class="tabs">@foreach($plan['halls'] as $n => $h)<button type="button" data-tab="{{ $n }}" class="{{ $n === 0 ? 'on' : '' }}">{{ $h['name'] }}</button>@endforeach</div>
@endif
@foreach($plan['halls'] as $n => $h)
  <div class="plan" data-panel="{{ $n }}" @if($n > 0) hidden @endif>
    @include('evenements._floor', ['hall' => $h, 'mode' => 'visit'])
  </div>
@endforeach
<div class="legend">
  @foreach($plan['categories'] as $c)<span><i style="background:{{ $c['color'] ?? '#1F6FEB' }}"></i>{{ $c['name'] }}</span>@endforeach
</div>
<div style="display:flex;gap:10px;margin-top:16px;flex-wrap:wrap">
  @if($programme)<a class="btn ghost" style="flex:1" href="{{ $programme }}">Programme</a>@endif
  @if($directory)<a class="btn ghost" style="flex:1" href="{{ $directory }}">Annuaire des exposants</a>@endif
  @if($ticketing)<a class="btn" style="flex:1" href="{{ $ticketing }}">S'inscrire</a>@endif
</div>
<script>
(function () {
  var tabs = document.querySelectorAll('[data-tab]'), panels = document.querySelectorAll('[data-panel]');
  function show(n) { panels.forEach(function (p) { p.hidden = p.dataset.panel != n; }); tabs.forEach(function (t) { t.classList.toggle('on', t.dataset.tab == n); }); }
  tabs.forEach(function (t) { t.addEventListener('click', function () { show(t.dataset.tab); }); });
  var q = document.getElementById('q'), found = document.getElementById('found');
  function norm(s) { return (s || '').toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, ''); }
  q.addEventListener('input', function () {
    var v = norm(q.value.trim()), hits = [];
    document.querySelectorAll('.floor').forEach(function (svg) { svg.classList.toggle('searching', v.length > 0); });
    document.querySelectorAll('.floor .sp').forEach(function (g) {
      var ok = v.length > 0 && (norm(g.dataset.code).indexOf(v) === 0 || norm(g.dataset.name).indexOf(v) >= 0);
      g.classList.toggle('hit', ok);
      if (ok) hits.push(g);
    });
    if (!v) { found.textContent = ''; return; }
    if (!hits.length) { found.textContent = 'Aucun stand trouvé.'; return; }
    var first = hits[0].closest('[data-panel]'); if (first) show(first.dataset.panel);
    found.innerHTML = '';
    hits.slice(0, 8).forEach(function (g) {
      var a = document.createElement('a');
      a.textContent = 'Stand ' + g.dataset.code.toUpperCase() + (g.dataset.display ? ' — ' + g.dataset.display : '');
      a.style.display = 'block';
      a.onclick = function () { show(g.closest('[data-panel]').dataset.panel); g.scrollIntoView({ behavior: 'smooth', block: 'center', inline: 'center' }); };
      found.appendChild(a);
    });
  });
})();
</script>
@endsection
