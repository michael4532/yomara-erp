<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/** Accusés de réception : dernier message arrivé sur un appareil du membre (« distribué »). */
return new class extends Migration
{
    public function up(): void
    {
        if (Schema::hasColumn('chat_members', 'last_delivered_id')) {
            return;
        }
        Schema::table('chat_members', function (Blueprint $t) {
            $t->unsignedBigInteger('last_delivered_id')->default(0)->after('last_read_id');
        });
        DB::table('chat_members')->update(['last_delivered_id' => DB::raw('last_read_id')]);
    }

    public function down(): void
    {
        if (Schema::hasColumn('chat_members', 'last_delivered_id')) {
            Schema::table('chat_members', fn (Blueprint $t) => $t->dropColumn('last_delivered_id'));
        }
    }
};
