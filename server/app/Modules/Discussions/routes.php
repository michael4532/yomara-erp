<?php

use App\Modules\Discussions\DiscussionsController as C;
use Illuminate\Support\Facades\Route;

// Toute personne de l'entreprise discute avec ses collègues (aucun droit particulier)
Route::get('conversations', [C::class, 'index']);
Route::post('conversations', [C::class, 'store']);
Route::get('people', [C::class, 'people']);
Route::get('unread', [C::class, 'unread']);
// Temps réel : connexion en attente, saisie en cours ; fond d'écran personnel
Route::get('files', [C::class, 'files']);
Route::get('live', [C::class, 'live'])->middleware('throttle:240,1');
Route::post('conversations/{id}/typing', [C::class, 'typing'])->whereUuid('id')->middleware('throttle:60,1');
Route::post('wallpaper', [C::class, 'wallpaper'])->middleware('throttle:10,1');
Route::put('conversations/{id}', [C::class, 'update'])->whereUuid('id');
Route::post('conversations/{id}/members', [C::class, 'addMembers'])->whereUuid('id');
Route::delete('conversations/{id}/members/{uid}', [C::class, 'removeMember'])->whereUuid('id')->whereNumber('uid');
Route::get('conversations/{id}/messages', [C::class, 'messages'])->whereUuid('id');
Route::post('conversations/{id}/messages', [C::class, 'send'])->whereUuid('id')->middleware('throttle:120,1');
Route::post('conversations/{id}/uploads', [C::class, 'uploadInit'])->whereUuid('id')->middleware('throttle:60,1');
Route::post('uploads/{uid}', [C::class, 'uploadChunk'])->whereUuid('uid')->middleware('throttle:1200,1');
Route::post('uploads/{uid}/complete', [C::class, 'uploadComplete'])->whereUuid('uid')->middleware('throttle:60,1');
Route::post('conversations/{id}/read', [C::class, 'read'])->whereUuid('id');
Route::post('conversations/{id}/meet', [C::class, 'meet'])->whereUuid('id')->middleware('throttle:20,1');
Route::put('messages/{mid}', [C::class, 'edit'])->whereNumber('mid');
Route::delete('messages/{mid}', [C::class, 'destroy'])->whereNumber('mid');
Route::post('messages/{mid}/forward', [C::class, 'forward'])->whereNumber('mid')->middleware('throttle:60,1');
Route::post('messages/{mid}/join', [C::class, 'joinMeet'])->whereNumber('mid');

// Messagerie entre entreprises (plateforme Yomara et installations reliées) : employés ouverts par l'administrateur
Route::get('external/status', [C::class, 'xStatus']);
Route::get('external/settings', [C::class, 'xSettings'])->middleware('perm:core.users.manage');
Route::put('external/settings', [C::class, 'xSaveSettings'])->middleware(['perm:core.users.manage', 'throttle:20,1']);
Route::get('external/people', [C::class, 'xPeople'])->middleware('throttle:60,1');
Route::get('external/conversations', [C::class, 'xList'])->middleware('throttle:120,1');
Route::post('external/conversations', [C::class, 'xOpen'])->middleware('throttle:30,1');
Route::get('external/conversations/{id}/messages', [C::class, 'xMessages'])->whereUuid('id')->middleware('throttle:240,1');
Route::post('external/conversations/{id}/messages', [C::class, 'xSend'])->whereUuid('id')->middleware('throttle:60,1');
