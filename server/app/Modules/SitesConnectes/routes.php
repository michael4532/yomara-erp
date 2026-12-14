<?php

use App\Modules\SitesConnectes\SitesConnectesController as C;
use Illuminate\Support\Facades\Route;

Route::middleware('perm:sites_connectes.view,sites_connectes.manage')->group(function () {
    Route::get('sites', [C::class, 'index']);
    Route::get('stats', [C::class, 'stats']);
    Route::get('forms', [C::class, 'forms']);
    Route::get('calls', [C::class, 'calls']);
    Route::get('sites/{id}/routing', [C::class, 'routing'])->whereNumber('id');
});
Route::middleware('perm:sites_connectes.manage')->group(function () {
    Route::post('sites', [C::class, 'store']);
    Route::put('sites/{id}', [C::class, 'update'])->whereNumber('id');
    Route::post('sites/{id}/rotate', [C::class, 'rotate'])->whereNumber('id');
    Route::delete('sites/{id}', [C::class, 'destroy'])->whereNumber('id');
    Route::put('forms/{id}', [C::class, 'updateForm'])->whereNumber('id');
    Route::put('sites/{id}/routing', [C::class, 'saveRouting'])->whereNumber('id');
});
