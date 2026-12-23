<?php

use App\Modules\Evenements\EvenementsController as C;
use Illuminate\Support\Facades\Route;

Route::middleware('perm:evenements.view,evenements.sell,evenements.manage')->group(function () {
    Route::get('events/{id}/stats', [C::class, 'stats'])->whereUuid('id');
    Route::get('events/{id}/plan', [C::class, 'plan'])->whereUuid('id');
    Route::get('events/{id}/floor-plan', [C::class, 'floorPlan'])->whereUuid('id');
    Route::get('events/{id}/plan.pdf', [C::class, 'planPdf'])->whereUuid('id')->middleware('throttle:20,1');
    // Fil d'activité de l'événement et d'une fiche (messages de l'espace exposant compris)
    Route::get('events/{id}/activity', [C::class, 'activity'])->whereUuid('id');
    Route::get('bookings/{id}/activity', [C::class, 'bookingActivity'])->whereUuid('id');
    Route::post('bookings/{id}/read', [C::class, 'markRead'])->whereUuid('id');
    // Programme en PDF : créateur, responsable et personnes désignées (contrôlé dans le contrôleur)
    Route::post('events/{id}/program-pdf', [C::class, 'programPdf'])->whereUuid('id');
});
Route::middleware('perm:evenements.sell,evenements.manage')->group(function () {
    Route::post('bookings/{id}/checkin', [C::class, 'checkin'])->whereUuid('id');
    Route::post('bookings/{id}/space', [C::class, 'spaceAccess'])->whereUuid('id');
    Route::post('bookings/{id}/space/send', [C::class, 'spaceSend'])->whereUuid('id')->middleware('throttle:20,1');
    Route::post('bookings/{id}/messages', [C::class, 'reply'])->whereUuid('id')->middleware('throttle:60,1');
    Route::post('bookings/{id}/benefits', [C::class, 'benefit'])->whereUuid('id');
});
Route::middleware('perm:evenements.manage')->group(function () {
    Route::get('team-users', [C::class, 'teamUsers']);
    Route::post('run', [C::class, 'run']);
});
// Responsable des événements, ou chef de projet sur les événements de son projet (contrôlé dans le contrôleur)
Route::middleware('perm:evenements.manage,evenements.lead')->group(function () {
    Route::post('bookings/{id}/invoice-balance', [C::class, 'invoiceBalance'])->whereUuid('id');
    Route::post('bookings/{id}/mark-paid', [C::class, 'markPaid'])->whereUuid('id');
    Route::post('bookings/{id}/profile', [C::class, 'profile'])->whereUuid('id');
    Route::post('events/{id}/spaces/generate', [C::class, 'generateSpaces'])->whereUuid('id');
    Route::post('events/{id}/plan-bg', [C::class, 'planBackground'])->whereUuid('id');
});
