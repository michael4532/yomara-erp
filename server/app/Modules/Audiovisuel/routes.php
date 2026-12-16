<?php

use App\Modules\Audiovisuel\AudiovisuelController as C;
use Illuminate\Support\Facades\Route;

Route::middleware('perm:audiovisuel.use,audiovisuel.view,audiovisuel.manage')->group(function () {
    Route::get('meta', [C::class, 'meta']);
    Route::get('productions', [C::class, 'index']);
    Route::get('productions/{id}', [C::class, 'show'])->whereNumber('id');
    Route::get('planning', [C::class, 'planning']);
    Route::get('workload', [C::class, 'workload']);
    Route::get('my-tasks', [C::class, 'myTasks']);
    Route::put('shoots/{shoot}', [C::class, 'updateShoot'])->whereNumber('shoot');
    Route::put('tasks/{task}', [C::class, 'updateTask'])->whereNumber('task');
});
Route::middleware('perm:audiovisuel.manage')->group(function () {
    Route::post('productions', [C::class, 'store']);
    Route::put('productions/{id}', [C::class, 'update'])->whereNumber('id');
    Route::delete('productions/{id}', [C::class, 'destroy'])->whereNumber('id');
    Route::post('productions/{id}/shoots', [C::class, 'storeShoot'])->whereNumber('id');
    Route::delete('shoots/{shoot}', [C::class, 'destroyShoot'])->whereNumber('shoot');
    Route::post('productions/{id}/tasks', [C::class, 'storeTask'])->whereNumber('id');
    Route::delete('tasks/{task}', [C::class, 'destroyTask'])->whereNumber('task');
    Route::post('productions/{id}/versions', [C::class, 'storeVersion'])->whereNumber('id');
    Route::post('versions/{version}/send', [C::class, 'sendVersion'])->whereNumber('version');
    Route::delete('versions/{version}', [C::class, 'destroyVersion'])->whereNumber('version');
});
