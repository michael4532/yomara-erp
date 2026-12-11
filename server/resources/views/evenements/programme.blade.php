@extends('rdv.layout')
@section('title', 'Programme — '.$event->name)
@section('robots', 'index')
@section('footer', 'Programme de l\'événement')
@section('content')
  <style>
    .it { display:flex; gap:14px; padding:12px 0; border-bottom:1px solid #EEF1F6 } .it:last-child { border:0 }
    .hr { min-width:78px; font-weight:800; color:var(--blue) } .hr small { display:block; color:var(--muted); font-weight:600 }
    .kd { display:inline-block; font-size:12px; padding:2px 9px; border-radius:20px; background:#EEF3FF; color:var(--blue); font-weight:700; margin-bottom:4px }
    .kd.pause { background:#F4F6FB; color:var(--muted) }
  </style>
  <div class="card">
    <h2 style="margin-bottom:4px">{{ $event->name }}</h2>
    <div class="muted">{{ $event->start_date->format('d/m/Y') }}{{ $event->end_date->ne($event->start_date) ? ' au '.$event->end_date->format('d/m/Y') : '' }}{{ $event->venue ? ' · '.$event->venue : '' }}{{ $event->city ? ', '.$event->city : '' }}</div>
    @if($pdf)<a class="btn" style="margin-top:14px" href="{{ $pdf }}" target="_blank" rel="noopener">Télécharger le programme (PDF)</a>@endif
  </div>
  @foreach($days as $day => $items)
    <div class="card">
      <h2>{{ ucfirst(\Illuminate\Support\Carbon::parse($day)->locale('fr')->isoFormat('dddd D MMMM')) }}</h2>
      @foreach($items as $i)
        <div class="it">
          <div class="hr">{{ $i->start_time ?: '—' }}@if($i->end_time)<small>{{ $i->end_time }}</small>@endif</div>
          <div style="flex:1">
            <span class="kd {{ $i->kind === 'pause' ? 'pause' : '' }}">{{ $kinds[$i->kind] ?? $i->kind }}</span>
            <div><b>{{ $i->title }}</b></div>
            @if($i->speaker)<div class="muted">{{ $i->speaker }}</div>@endif
            @if($i->place)<div class="muted">📍 {{ $i->place }}</div>@endif
            @if($i->description)<div style="margin-top:4px;font-size:14px">{!! nl2br(e($i->description)) !!}</div>@endif
          </div>
        </div>
      @endforeach
    </div>
  @endforeach
  @if($ticketing)<a class="btn" style="margin-bottom:10px" href="{{ $ticketing }}">S'inscrire / prendre son billet</a>@endif
  @if($directory)<a class="btn ghost" href="{{ $directory }}">Voir les exposants</a>@endif
  @if($event->status !== 'draft')<a class="btn ghost" style="margin-top:10px" href="{{ url('/salon/'.$event->public_token.'/plan') }}">Plan de l'événement</a>@endif
@endsection
