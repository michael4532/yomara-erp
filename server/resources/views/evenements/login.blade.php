@extends('rdv.layout')
@section('title', 'Espace exposant')
@section('footer', 'Espace exposant')
@section('content')
  <div class="card">
    <h2>Mon espace exposant</h2>
    <p class="muted" style="margin-top:0">Votre accès se fait par un lien personnel, sans mot de passe. Indiquez l'e-mail ou le numéro de téléphone donné à l'organisateur : nous vous renvoyons votre lien par e-mail ou WhatsApp.</p>
    @if($sent)<div class="flash ok">Si un espace exposant actif correspond, le lien vient de vous être envoyé. Pensez à regarder vos courriers indésirables.</div>@endif
    @if($errors->any())<div class="flash bad">{{ $errors->first() }}</div>@endif
    <form method="post">
      @csrf
      <input class="hp" name="website" tabindex="-1" autocomplete="off">
      <label for="contact">E-mail ou téléphone</label>
      <input id="contact" name="contact" required maxlength="120" value="{{ old('contact') }}" placeholder="exemple@entreprise.com ou 07 00 00 00 00">
      <button class="btn" style="margin-top:14px">Recevoir mon lien</button>
    </form>
  </div>
  <p class="muted" style="text-align:center">Pas encore d'accès ? L'organisateur l'ouvre après votre inscription : contactez-le.</p>
@endsection
