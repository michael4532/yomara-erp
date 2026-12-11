@extends('rdv.layout')
@section('title', 'Mon espace exposant')
@section('footer', 'Espace exposant')
@section('content')
  <style>
    .tabs { display:flex; gap:6px; overflow-x:auto; margin:0 0 14px; position:sticky; top:0; background:var(--bg); padding:6px 0; z-index:2 }
    .tabs a { padding:8px 14px; border-radius:20px; border:1px solid var(--line); background:#fff; color:var(--night); font-weight:600; font-size:14px; white-space:nowrap }
    .kpis { display:grid; grid-template-columns:repeat(3,1fr); gap:10px; margin-top:12px }
    .kpi { border:1px solid var(--line); border-radius:12px; padding:10px 12px } .kpi small { color:var(--muted); display:block; font-size:12px } .kpi b { font-size:17px }
    .ben { display:flex; gap:10px; align-items:flex-start; padding:9px 0; border-bottom:1px solid #EEF1F6 } .ben:last-child { border:0 }
    .ben i { width:22px; height:22px; border-radius:50%; flex:none; display:flex; align-items:center; justify-content:center; font-style:normal; font-size:13px; font-weight:800 }
    .ben .y { background:#E7F6EE; color:var(--ok) } .ben .n { background:#FFF6DB; color:#9A6B00 }
    .msg { padding:10px 12px; border-radius:12px; margin:8px 0; max-width:88% } .msg.me { background:#EAF1FF; margin-left:auto } .msg.team { background:#F4F6FB; border:1px solid var(--line) }
    .msg small { display:block; color:var(--muted); font-size:12px; margin-top:4px }
    .tip { background:#FFF9E6; border:1px solid #F5E2A8; border-radius:12px; padding:10px 12px; font-size:13.5px; color:#5E4A0A; margin-bottom:12px }
    @media (max-width:520px) { .kpis { grid-template-columns:1fr 1fr } }
  </style>

  <div class="card">
    <div style="display:flex;gap:12px;align-items:center">
      <div class="logo" style="width:56px;height:56px;border:1px solid var(--line)">@if($logo)<img src="{{ $logo }}" alt="">@else{{ mb_substr($b->exhibitor_name ?: '?', 0, 1) }}@endif</div>
      <div style="flex:1">
        <h2 style="margin:0">{{ $b->exhibitor_name }}</h2>
        <div class="muted">{{ $event->name }} · {{ $event->start_date->format('d/m/Y') }}{{ $event->end_date->ne($event->start_date) ? ' au '.$event->end_date->format('d/m/Y') : '' }}{{ $event->venue ? ' · '.$event->venue : '' }}</div>
      </div>
    </div>
  </div>

  <nav class="tabs">
    <a href="#resume">Mon dossier</a>
    @if($benefits)<a href="#avantages">Mes avantages</a>@endif
    <a href="#fiche">Ma fiche entreprise</a>
    @if($programme)<a href="{{ $programme }}">Programme</a>@endif
    @if($event->status !== 'draft')<a href="{{ url('/salon/'.$event->public_token.'/plan') }}">Plan</a>@endif
    <a href="#support">Assistance</a>
  </nav>

  @if($error)<div class="flash bad">{{ $error }}</div>@endif

  <section id="resume" class="card">
    <h2>Mon dossier</h2>
    <div class="tip">Bienvenue dans votre espace. Vous y suivez votre réservation et vos paiements, vous complétez la fiche de votre entreprise (utilisée par les équipes et dans l'annuaire des exposants) et vous écrivez à l'organisateur en cas de besoin.</div>
    <div class="row"><span>Réservation</span><b>{{ $b->number }}</b></div>
    <div class="row"><span>Catégorie</span><b>{{ rtrim($categoryLabel, 's') }}</b></div>
    @if($codes)<div class="row"><span>Stand(s)</span><b>{{ $codes }}</b></div>@endif
    @if($packages)<div class="row"><span>Formule(s) et options</span><b style="text-align:right">{{ implode(', ', $packages) }}</b></div>@endif
    <div class="row"><span>État</span><b>{{ ['option' => 'Option en attente de confirmation', 'confirmed' => 'Confirmée'][$b->status] ?? $b->status }}</b></div>
    <div class="kpis">
      <div class="kpi"><small>Montant total TTC</small><b>{{ number_format($a['total'], 0, ',', ' ') }} {{ $cur }}</b></div>
      <div class="kpi"><small>Déjà réglé</small><b style="color:var(--ok)">{{ number_format($paid, 0, ',', ' ') }} {{ $cur }}</b></div>
      <div class="kpi"><small>Reste à régler</small><b style="color:{{ $due > 0 ? 'var(--bad)' : 'var(--ok)' }}">{{ number_format($due, 0, ',', ' ') }} {{ $cur }}</b></div>
    </div>
    @if(count($invoices))
      <p class="muted" style="margin:14px 0 4px">Factures</p>
      @foreach($invoices as $i)
        <div class="row"><span>{{ $i['kind'] === 'deposit' ? 'Acompte' : 'Facture' }} {{ $i['number'] }}</span><b>{{ number_format($i['total'], 0, ',', ' ') }} {{ $cur }} · {{ $i['payment_status'] === 'paid' ? 'payée' : ($i['amount_paid'] > 0 ? 'en partie payée' : 'à régler') }}</b></div>
      @endforeach
    @endif
    @if($payUrl)<a class="btn" style="margin-top:12px" href="{{ $payUrl }}">Payer en ligne</a>@endif
  </section>

  @if($benefits)
  <section id="avantages" class="card">
    <h2>Mes avantages</h2>
    <p class="muted" style="margin-top:0">Ce que comprend votre formule. L'organisateur coche chaque avantage dès qu'il est livré.</p>
    @foreach($benefits as $x)
      <div class="ben"><i class="{{ $x['done'] ? 'y' : 'n' }}">{{ $x['done'] ? '✓' : '…' }}</i><div><b>{{ $x['text'] }}</b><div class="muted" style="font-size:12.5px">{{ $x['package'] }} · {{ $x['done'] ? 'livré' : 'en préparation' }}</div></div></div>
    @endforeach
  </section>
  @endif

  <form id="fiche" method="post" action="{{ url()->current() }}" enctype="multipart/form-data" class="card">
    @csrf
    <h2>Ma fiche entreprise</h2>
    @if($saved)<div class="flash ok">Fiche enregistrée{{ $b->profile_published ? ' et visible dans l\'annuaire' : '' }}. L'équipe de l'organisateur a été prévenue.</div>@endif
    <div class="tip">Ces informations servent aux équipes de l'organisateur (communication, catalogue, badges, signalétique) et, si vous le souhaitez, à l'annuaire des exposants visible par les visiteurs. Ajoutez un logo net, de préférence sur fond transparent.</div>
    <div style="display:flex;gap:14px;align-items:center">
      <div class="logo" style="width:72px;height:72px;border:1px solid var(--line)">@if($logo)<img src="{{ $logo }}" alt="">@else{{ mb_substr($b->exhibitor_name ?: '?', 0, 1) }}@endif</div>
      <div style="flex:1"><label style="margin-top:0">Logo (PNG, JPG, WEBP · 2 Mo max)</label><input type="file" name="logo" accept="image/png,image/jpeg,image/webp"></div>
    </div>
    @php
      $f = [['tagline', 'Accroche', 'Ex. : Le meilleur du cacao ivoirien'], ['sector', 'Secteur d\'activité', ''], ['description', 'Présentation de l\'entreprise', ''], ['products', 'Produits et services présentés', ''],
            ['offer', 'Offre spéciale salon', 'Ex. : -15 % pour toute commande sur le stand'], ['website', 'Site web', 'www.exemple.com'], ['email', 'E-mail de contact', ''], ['phone', 'Téléphone', ''], ['whatsapp', 'WhatsApp', ''],
            ['address', 'Adresse', ''], ['facebook', 'Facebook', ''], ['instagram', 'Instagram', ''], ['linkedin', 'LinkedIn', ''], ['tiktok', 'TikTok', ''], ['youtube', 'YouTube', '']];
    @endphp
    @foreach($f as [$k, $l, $ph])
      <label for="{{ $k }}">{{ $l }}</label>
      @if(in_array($k, ['description', 'products'], true))
        <textarea id="{{ $k }}" name="{{ $k }}" rows="4" maxlength="4000" placeholder="{{ $ph }}">{{ old($k, $p[$k] ?? '') }}</textarea>
      @else
        <input id="{{ $k }}" name="{{ $k }}" maxlength="300" value="{{ old($k, $p[$k] ?? '') }}" placeholder="{{ $ph }}">
      @endif
    @endforeach
    @if($b->status === 'confirmed')
      <label style="display:flex;gap:8px;align-items:center;font-weight:600"><input type="checkbox" name="published" value="1" style="width:auto" @checked($b->profile_published)> Afficher ma fiche dans l'annuaire public des exposants</label>
    @else
      <p class="muted">Votre fiche pourra être publiée dans l'annuaire dès la confirmation de votre réservation.</p>
    @endif
    <button class="btn" style="margin-top:14px">Enregistrer ma fiche</button>
    @if($directory)<a class="btn ghost" style="margin-top:10px" href="{{ $directory }}">Voir l'annuaire des exposants</a>@endif
  </form>

  <section id="support" class="card">
    <h2>Assistance</h2>
    <p class="muted" style="margin-top:0">Un problème, une question sur votre stand, vos badges, un paiement ? Écrivez-nous ici : l'équipe de l'organisateur vous répond dans cet espace et par e-mail ou WhatsApp.</p>
    @if($sent)<div class="flash ok">Message envoyé. Nous vous répondons au plus vite.</div>@endif
    @forelse($messages as $m)
      <div class="msg {{ $m['from'] === 'exhibitor' ? 'me' : 'team' }}">{!! nl2br(e($m['body'])) !!}<small>{{ $m['from'] === 'exhibitor' ? 'Vous' : ($m['actor'] ?: $company->name) }} · {{ \Illuminate\Support\Carbon::parse($m['at'])->timezone(config('app.timezone'))->format('d/m/Y H:i') }}</small></div>
    @empty
      <p class="muted">Aucun message pour l'instant.</p>
    @endforelse
    <form method="post" action="{{ url('/salon/'.$event->public_token.'/r/'.$b->public_token.'/message') }}">
      @csrf
      <input class="hp" name="website" tabindex="-1" autocomplete="off">
      <label for="body">Votre message</label>
      <textarea id="body" name="body" rows="4" maxlength="3000" required placeholder="Décrivez votre demande"></textarea>
      <button class="btn" style="margin-top:10px">Envoyer</button>
    </form>
  </section>
  <p class="muted" style="text-align:center">Ce lien vous est personnel. Lien perdu ? <a href="{{ url('/exposant') }}">Recevez-le à nouveau</a>.</p>
@endsection
