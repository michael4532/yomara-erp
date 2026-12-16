@extends('rdv.layout')
@section('title', $p->title)
@section('footer', 'Validation de vidéo')
@section('content')
  @if($ok)<div class="flash ok">{{ $ok }}</div>@endif
  @if($error)<div class="flash bad">{{ $error }}</div>@endif
  @if($errors->any())<div class="flash bad">{{ $errors->first() }}</div>@endif
  <div class="card">
    <div class="muted">{{ $p->number }} · version {{ $v->number }}@if($v->label) · {{ $v->label }}@endif · envoyée le {{ $v->sent_at?->format('d/m/Y') }}</div>
    <h2 style="font-size:22px;margin:6px 0">{{ $p->title }}</h2>
    @if($v->message)<p style="white-space:pre-line">{{ $v->message }}</p>@endif
    @if($embed)
      <div style="position:relative;padding-top:56.25%;border-radius:10px;overflow:hidden;background:#000;margin:12px 0">
        <iframe src="{{ $embed }}" style="position:absolute;inset:0;width:100%;height:100%;border:0" allow="autoplay; fullscreen; picture-in-picture" allowfullscreen></iframe>
      </div>
    @endif
    <p><a class="btn ghost" href="{{ $v->url }}" target="_blank" rel="noopener">Ouvrir la vidéo ↗</a></p>
  </div>
  @if($v->status === 'approved')
    <div class="flash ok">Validée par {{ $v->decided_by }} le {{ $v->decided_at?->format('d/m/Y à H:i') }}.</div>
  @elseif($v->status === 'changes')
    <div class="card"><b>Modifications demandées</b> par {{ $v->decided_by }} le {{ $v->decided_at?->format('d/m/Y') }} :<p style="white-space:pre-line">{{ $v->client_comment }}</p><p class="muted">L'équipe prépare une nouvelle version.</p></div>
  @elseif($v->status === 'sent')
    <form class="card" method="post" action="{{ url('/video/'.$v->token) }}">
      @csrf
      <h2>Votre avis</h2>
      <label for="name">Votre nom</label>
      <input id="name" name="name" required value="{{ old('name') }}">
      <label for="comment">Vos remarques (avec le minutage si possible : « à 0:42, couper le plan »)</label>
      <textarea id="comment" name="comment" rows="5">{{ old('comment') }}</textarea>
      <div style="display:flex;gap:10px;margin-top:14px;flex-wrap:wrap">
        <button class="btn" style="flex:1;background:var(--ok)" name="decision" value="approve">Je valide cette version</button>
        <button class="btn ghost" style="flex:1" name="decision" value="changes">Je demande des modifications</button>
      </div>
    </form>
  @endif
@endsection
