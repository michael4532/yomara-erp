<?php

use App\Modules\Activite\ActiviteController as C;
use App\Modules\Activite\DocController as D;
use Illuminate\Support\Facades\Route;

Route::middleware('perm:activite.use,activite.view_all')->group(function () {
    Route::get('report', [C::class, 'current']);
    Route::post('report', [C::class, 'save']);
    Route::get('report/file/{format}', [C::class, 'draftFile'])->whereIn('format', ['pdf', 'word']);
    Route::get('reports', [C::class, 'index']);
    Route::get('reports/{id}', [C::class, 'show'])->whereNumber('id');
    Route::get('reports/{id}/file/{format}', [C::class, 'file'])->whereNumber('id')->whereIn('format', ['pdf', 'word']);
    Route::post('reports/{id}/send', [C::class, 'send'])->whereNumber('id');
    Route::post('reports/{id}/review', [C::class, 'review'])->whereNumber('id');
    Route::get('supervisors', [C::class, 'supervisors']);
    Route::post('entries', [C::class, 'storeEntry']);
    Route::put('entries/{id}', [C::class, 'updateEntry'])->whereNumber('id');
    Route::delete('entries/{id}', [C::class, 'deleteEntry'])->whereNumber('id');

    // Rapports rédigés librement
    Route::get('docs', [D::class, 'index']);
    Route::post('docs', [D::class, 'store']);
    Route::get('docs/{id}', [D::class, 'show'])->whereNumber('id');
    Route::put('docs/{id}', [D::class, 'update'])->whereNumber('id');
    Route::delete('docs/{id}', [D::class, 'destroy'])->whereNumber('id');
    Route::post('docs/{id}/duplicate', [D::class, 'duplicate'])->whereNumber('id');
    Route::post('docs/{id}/send', [D::class, 'send'])->whereNumber('id');
    Route::post('docs/{id}/review', [D::class, 'review'])->whereNumber('id');
    Route::get('docs/{id}/file/{format}', [D::class, 'file'])->whereNumber('id')->whereIn('format', ['pdf', 'word']);
    Route::post('docs/media', [D::class, 'media']);
    Route::get('doc-templates', [D::class, 'templates']);
    Route::post('doc-templates', [D::class, 'storeTemplate']);
    Route::put('doc-templates/{id}', [D::class, 'updateTemplate'])->whereNumber('id');
    Route::delete('doc-templates/{id}', [D::class, 'destroyTemplate'])->whereNumber('id');
});
