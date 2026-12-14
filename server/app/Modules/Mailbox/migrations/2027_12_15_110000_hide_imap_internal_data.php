<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/** Messages techniques des serveurs IMAP (« Mail System Internal Data ») déjà rapatriés : retirés des listes. */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasTable('mb_messages')) {
            return;
        }
        DB::table('mb_messages')->whereNull('deleted_at')
            ->where(fn ($w) => $w->where('subject', 'like', "DON'T DELETE THIS MESSAGE -- FOLDER INTERNAL DATA%")->orWhere('from_name', 'Mail System Internal Data'))
            ->update(['deleted_at' => now(), 'updated_at' => now()]);
    }

    public function down(): void {}
};
