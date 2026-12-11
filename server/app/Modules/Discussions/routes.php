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
Route::post('conversations/{id}/read', [C::class, 'read'])->whereUuid('id');
Route::post('conversations/{id}/meet', [C::class, 'meet'])->whereUuid('id')->middleware('throttle:20,1');
Route::put('messages/{mid}', [C::class, 'edit'])->whereNumber('mid');
Route::delete('messages/{mid}', [C::class, 'destroy'])->whereNumber('mid');
Route::post('messages/{mid}/join', [C::class, 'joinMeet'])->whereNumber('mid');
