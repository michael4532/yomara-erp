@extends('install.layout')
@section('content')
  <h2>Installation terminée</h2>
  <p class="sub">Connectez-vous avec <strong>{{ $email }}</strong>.</p>
  <label>Application web</label>
  <pre>{{ $appUrl }}</pre>
  <label>Adresse du serveur pour les applications Windows, Mac et Linux</label>
  <pre>{{ $apiUrl }}</pre>
  <label>Tâche cron à ajouter (cPanel → Tâches cron, toutes les minutes)</label>
  <pre>{{ $cron }}</pre>
  @if ($registered === true)
    <div class="alert" style="background:#E8F7EE;border-color:#B7E4C7;color:#14532D">Installation enregistrée auprès de Yomara : licence gratuite active, mises à jour automatiques et boutique de modules disponibles dans l'ERP.</div>
  @elseif (is_string($registered))
    <div class="alert">Enregistrement auprès de Yomara impossible pour l'instant ({{ $registered }}). Vous pourrez le faire depuis l'ERP : Société › Compte Yomara & modules.</div>
  @endif
  <a class="btn" href="{{ $appUrl }}">Ouvrir Yomara ERP</a>
@endsection
