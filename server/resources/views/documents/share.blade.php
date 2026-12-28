@extends('signature.layout')
@section('title', $s->file_id ? ($files->first()->name ?? 'Document partagé') : ($folder->name ?? 'Dossier partagé'))
@section('subtitle', $s->file_id ? 'Document partagé avec vous' : 'Dossier partagé avec vous')
@section('footer', 'Partage de documents')
@php
  $imgExt = ['jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp'];
  $fmt = fn ($b) => $b >= 1048576 ? number_format($b / 1048576, 1, ',', ' ').' Mo' : max(1, round($b / 1024)).' Ko';
  $color = function ($e) {
      $e = strtolower((string) $e);
      return match (true) {
          $e === 'pdf' => '#D93025',
          in_array($e, ['doc', 'docx', 'odt', 'rtf', 'txt'], true) => '#1F6FEB',
          in_array($e, ['xls', 'xlsx', 'ods', 'csv'], true) => '#12A150',
          in_array($e, ['ppt', 'pptx', 'odp'], true) => '#E8710A',
          in_array($e, ['mp4', 'mov', 'avi', 'mkv', 'webm'], true) => '#7C3AED',
          in_array($e, ['mp3', 'wav', 'm4a', 'ogg'], true) => '#DB2777',
          in_array($e, ['zip', 'rar', '7z'], true) => '#5B6B85',
          default => '#0B1B3A',
      };
  };
  $many = $files->count() > 1;
@endphp
@section('style')
  .hero .in, main { max-width:1120px; }
  .bar { display:flex; flex-wrap:wrap; gap:10px; align-items:center; justify-content:space-between; margin-bottom:14px; }
  .bar h2 { margin:0; } .bar .sub { color:var(--muted); font-size:13.5px; }
  .tools { display:flex; flex-wrap:wrap; gap:8px; align-items:center; }
  .seg { display:inline-flex; border:1px solid var(--line); border-radius:10px; overflow:hidden; background:#fff; }
  .seg button { border:0; background:none; padding:8px 12px; font:inherit; font-size:13.5px; font-weight:700; color:var(--muted); cursor:pointer; display:flex; gap:6px; align-items:center; }
  .seg button[aria-pressed=true] { background:var(--night); color:#fff; }
  .seg svg, .dl svg { width:16px; height:16px; }
  .selall { display:flex; gap:8px; align-items:center; font-size:14px; font-weight:600; cursor:pointer; margin:0; }
  .selall input, .pick input { width:18px; height:18px; accent-color:var(--blue); cursor:pointer; margin:0; }
  .btn.small.ghost { border:1px solid var(--line); }
  /* Grille */
  .files.grid { list-style:none; margin:0; padding:0; display:grid; grid-template-columns:repeat(auto-fill, minmax(190px, 1fr)); gap:14px; }
  .files.grid li { position:relative; border:1px solid var(--line); border-radius:14px; overflow:hidden; background:#fff; transition:box-shadow .15s, border-color .15s; }
  .files.grid li:hover { box-shadow:0 8px 24px rgba(11,27,58,.10); }
  .files.grid li.on { border-color:var(--blue); box-shadow:0 0 0 2px var(--blue) inset; }
  .files.grid .thumb { aspect-ratio:4/3; background:#F1F4FA; display:flex; align-items:center; justify-content:center; cursor:pointer; overflow:hidden; }
  .files.grid .thumb img { width:100%; height:100%; object-fit:cover; display:block; }
  .files.grid .meta { padding:10px 12px 12px; display:flex; gap:8px; align-items:center; }
  .files.grid .pick { position:absolute; top:8px; left:8px; background:rgba(255,255,255,.92); border-radius:8px; padding:5px; display:flex; box-shadow:0 1px 4px rgba(0,0,0,.15); }
  /* Liste */
  .files.list { list-style:none; margin:0; padding:0; }
  .files.list li { display:flex; gap:12px; align-items:center; padding:10px 4px; border-top:1px solid var(--line); }
  .files.list li:first-child { border-top:0; } .files.list li.on { background:#F3F7FF; }
  .files.list .pick { display:flex; order:-1; }
  .files.list .thumb { width:52px; height:52px; border-radius:10px; overflow:hidden; background:#F1F4FA; display:flex; align-items:center; justify-content:center; flex:none; cursor:pointer; }
  .files.list .thumb img { width:100%; height:100%; object-fit:cover; }
  .files.list .thumb .ext { font-size:11px; padding:4px 6px; }
  .files.list .meta { flex:1; min-width:0; display:flex; gap:8px; align-items:center; }
  .ext { color:#fff; font-weight:800; font-size:13px; text-transform:uppercase; padding:6px 10px; border-radius:8px; letter-spacing:.5px; }
  .n { flex:1; min-width:0; } .n b { display:block; overflow:hidden; text-overflow:ellipsis; white-space:nowrap; font-size:14px; } .n span { color:var(--muted); font-size:12.5px; }
  .dl { flex:none; width:36px; height:36px; border-radius:10px; display:flex; align-items:center; justify-content:center; background:#EEF3FF; color:var(--blue); }
  .dl:hover { background:var(--blue); color:#fff; }
  /* Barre de sélection */
  .selbar { position:sticky; bottom:12px; margin-top:16px; background:var(--night); color:#fff; border-radius:14px; padding:10px 12px 10px 16px; display:none; gap:10px; align-items:center; justify-content:space-between; box-shadow:0 10px 30px rgba(11,27,58,.3); }
  .selbar.show { display:flex; } .selbar .btn { margin:0; width:auto; padding:10px 16px; font-size:14px; }
  .selbar .clear { background:none; border:0; color:#C9D4EA; font:inherit; font-size:14px; cursor:pointer; }
  /* Visionneuse */
  .lb { position:fixed; inset:0; background:rgba(6,12,26,.92); display:none; align-items:center; justify-content:center; z-index:10; }
  .lb.show { display:flex; } .lb img { max-width:92vw; max-height:82vh; border-radius:8px; box-shadow:0 10px 40px rgba(0,0,0,.5); }
  .lb .cap { position:absolute; bottom:18px; left:0; right:0; text-align:center; color:#fff; font-size:14px; display:flex; gap:14px; justify-content:center; align-items:center; }
  .lb .cap a { color:#fff; background:var(--blue); padding:8px 14px; border-radius:10px; font-weight:700; }
  .lb button { position:absolute; background:rgba(255,255,255,.12); color:#fff; border:0; width:48px; height:48px; border-radius:50%; font-size:26px; cursor:pointer; }
  .lb button:hover { background:rgba(255,255,255,.25); } .lb .x { top:16px; right:16px; } .lb .p { left:16px; } .lb .nx { right:16px; }
  @media (max-width:560px) { .files.grid { grid-template-columns:repeat(2, 1fr); gap:10px; } .bar { align-items:flex-start; } }
@endsection
@section('content')
@if(! $s->active())
  <div class="card"><p style="margin:0"><span class="pill bad">Lien expiré</span> Ce lien de partage n'est plus valide. Demandez un nouveau lien à {{ $company->name }}.</p></div>
@elseif($locked)
  <div class="card">
    <h2>Document protégé</h2>
    <p class="muted">Saisissez le mot de passe communiqué par {{ $company->name }}.</p>
    <form method="post" action="/d/{{ $token }}">@csrf
      <input type="text" name="password" autocomplete="off" style="-webkit-text-security:disc" required>
      <button class="btn" type="submit">Ouvrir</button>
    </form>
  </div>
@else
  <div class="card">
    <div class="bar">
      <div>
        <h2>{{ $s->file_id ? 'Document' : ($folder->name ?? 'Dossier') }}</h2>
        <div class="sub">{{ $files->count() }} fichier{{ $files->count() > 1 ? 's' : '' }} · {{ $fmt($files->sum('size')) }}@if($s->expires_at) · lien valable jusqu'au {{ $s->expires_at->format('d/m/Y') }}@endif</div>
      </div>
      @if($files->isNotEmpty())
      <div class="tools">
        <div class="seg" role="group" aria-label="Affichage">
          <button type="button" data-view="grid" aria-pressed="true" title="Grille"><svg viewBox="0 0 24 24" fill="currentColor"><path d="M3 3h8v8H3zm10 0h8v8h-8zM3 13h8v8H3zm10 0h8v8h-8z"/></svg>Grille</button>
          <button type="button" data-view="list" aria-pressed="false" title="Liste"><svg viewBox="0 0 24 24" fill="currentColor"><path d="M3 5h4v4H3zm6 1h12v2H9zM3 10h4v4H3zm6 1h12v2H9zM3 15h4v4H3zm6 1h12v2H9z"/></svg>Liste</button>
        </div>
        @if($many)
          <label class="selall"><input type="checkbox" id="all"> Tout sélectionner</label>
          <a class="btn small" href="/d/{{ $token }}/zip">Tout télécharger</a>
        @endif
      </div>
      @endif
    </div>
    @if($files->isEmpty())<p class="muted" style="margin:0">Aucun fichier disponible.</p>@endif
    <ul class="files grid" id="files">
      @foreach($files as $i => $f)
        @php $ext = strtolower((string) $f->extension); $isImg = in_array($ext, $imgExt, true); @endphp
        <li data-id="{{ $f->id }}">
          @if($many)<label class="pick" title="Sélectionner"><input type="checkbox" value="{{ $f->id }}"></label>@endif
          <div class="thumb" @if($isImg) data-img="/d/{{ $token }}/telecharger/{{ $f->id }}?inline=1" data-name="{{ $f->name }}" data-dl="/d/{{ $token }}/telecharger/{{ $f->id }}" @elseif($ext === 'pdf') data-open="/d/{{ $token }}/telecharger/{{ $f->id }}?inline=1" @endif>
            @if($isImg)
              <img src="/d/{{ $token }}/apercu/{{ $f->id }}" alt="{{ $f->name }}" loading="lazy">
            @else
              <span class="ext" style="background:{{ $color($ext) }}">{{ $ext ?: 'doc' }}</span>
            @endif
          </div>
          <div class="meta">
            <div class="n"><b title="{{ $f->name }}">{{ $f->name }}</b><span>{{ $fmt($f->size) }} · {{ $f->updated_at->format('d/m/Y') }}</span></div>
            <a class="dl" href="/d/{{ $token }}/telecharger/{{ $f->id }}" title="Télécharger" aria-label="Télécharger {{ $f->name }}"><svg viewBox="0 0 24 24" fill="currentColor"><path d="M11 3h2v9.6l3.3-3.3 1.4 1.4L12 16.4l-5.7-5.7 1.4-1.4 3.3 3.3zM4 18h16v2H4z"/></svg></a>
          </div>
        </li>
      @endforeach
    </ul>
    @if($many)
    <div class="selbar" id="selbar">
      <span id="selcount">0 sélectionné</span>
      <span style="display:flex;gap:12px;align-items:center"><button type="button" class="clear" id="clear">Annuler</button><a class="btn" id="dlsel" href="#">Télécharger la sélection</a></span>
    </div>
    @endif
  </div>
  <div class="lb" id="lb" aria-hidden="true">
    <button type="button" class="x" aria-label="Fermer">×</button>
    <button type="button" class="p" aria-label="Précédente">‹</button>
    <img alt="">
    <button type="button" class="nx" aria-label="Suivante">›</button>
    <div class="cap"><span></span><a href="#">Télécharger</a></div>
  </div>
@endif
@endsection
@section('script')
<script>
(function () {
  var list = document.getElementById('files'); if (!list) return;
  // Affichage grille ou liste, retenu sur cet appareil
  var key = 'dshare-view', btns = document.querySelectorAll('[data-view]');
  function setView(v) {
    list.className = 'files ' + v;
    btns.forEach(function (b) { b.setAttribute('aria-pressed', b.dataset.view === v ? 'true' : 'false'); });
    try { localStorage.setItem(key, v); } catch (e) {}
  }
  btns.forEach(function (b) { b.addEventListener('click', function () { setView(b.dataset.view); }); });
  try { var saved = localStorage.getItem(key); if (saved === 'list' || saved === 'grid') setView(saved); } catch (e) {}

  // Sélection et téléchargement groupé (archive ZIP)
  var boxes = Array.prototype.slice.call(list.querySelectorAll('.pick input'));
  var all = document.getElementById('all'), bar = document.getElementById('selbar');
  function refresh() {
    var ids = boxes.filter(function (b) { return b.checked; }).map(function (b) { return b.value; });
    boxes.forEach(function (b) { b.closest('li').classList.toggle('on', b.checked); });
    if (!bar) return;
    bar.classList.toggle('show', ids.length > 0);
    document.getElementById('selcount').textContent = ids.length + (ids.length > 1 ? ' fichiers sélectionnés' : ' fichier sélectionné');
    var a = document.getElementById('dlsel');
    a.href = ids.length === 1 ? '/d/{{ $token }}/telecharger/' + ids[0] : '/d/{{ $token }}/zip?f=' + ids.join(',');
    a.textContent = ids.length === 1 ? 'Télécharger le fichier' : 'Télécharger la sélection (ZIP)';
    if (all) { all.checked = ids.length === boxes.length; all.indeterminate = ids.length > 0 && ids.length < boxes.length; }
  }
  boxes.forEach(function (b) { b.addEventListener('change', refresh); });
  if (all) all.addEventListener('change', function () { boxes.forEach(function (b) { b.checked = all.checked; }); refresh(); });
  var clear = document.getElementById('clear');
  if (clear) clear.addEventListener('click', function () { boxes.forEach(function (b) { b.checked = false; }); refresh(); });

  // Aperçu : visionneuse pour les images, PDF dans un nouvel onglet
  var imgs = Array.prototype.slice.call(list.querySelectorAll('.thumb[data-img]'));
  var lb = document.getElementById('lb'), lbImg = lb.querySelector('img'), cur = 0;
  function show(i) {
    cur = (i + imgs.length) % imgs.length; var t = imgs[cur];
    lbImg.src = t.dataset.img; lb.querySelector('.cap span').textContent = t.dataset.name + (imgs.length > 1 ? '  ·  ' + (cur + 1) + ' / ' + imgs.length : '');
    lb.querySelector('.cap a').href = t.dataset.dl;
    lb.querySelector('.p').style.display = lb.querySelector('.nx').style.display = imgs.length > 1 ? '' : 'none';
    lb.classList.add('show'); lb.setAttribute('aria-hidden', 'false');
  }
  function hide() { lb.classList.remove('show'); lb.setAttribute('aria-hidden', 'true'); lbImg.removeAttribute('src'); }
  imgs.forEach(function (t, i) { t.addEventListener('click', function () { show(i); }); });
  list.querySelectorAll('.thumb[data-open]').forEach(function (t) { t.addEventListener('click', function () { window.open(t.dataset.open, '_blank', 'noopener'); }); });
  lb.querySelector('.x').addEventListener('click', hide);
  lb.querySelector('.p').addEventListener('click', function (e) { e.stopPropagation(); show(cur - 1); });
  lb.querySelector('.nx').addEventListener('click', function (e) { e.stopPropagation(); show(cur + 1); });
  lb.addEventListener('click', function (e) { if (e.target === lb) hide(); });
  document.addEventListener('keydown', function (e) {
    if (!lb.classList.contains('show')) return;
    if (e.key === 'Escape') hide(); else if (e.key === 'ArrowLeft') show(cur - 1); else if (e.key === 'ArrowRight') show(cur + 1);
  });
})();
</script>
@endsection
