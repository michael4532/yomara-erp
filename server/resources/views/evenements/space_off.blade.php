@extends('rdv.layout')
@section('title', 'Espace exposant')
@section('footer', 'Espace exposant')
@section('content')
  <div class="card">
    <h2>Accès suspendu</h2>
    <p>L'espace exposant de <b>{{ $b->exhibitor_name }}</b> pour « {{ $event->name }} » n'est pas ouvert pour le moment.</p>
    <p class="muted">Contactez l'organisateur{{ $company->phone ? ' au '.$company->phone : '' }}{{ $company->email ? ' ou à '.$company->email : '' }} : dès qu'il réactive votre accès, ce même lien fonctionne à nouveau.</p>
  </div>
@endsection
