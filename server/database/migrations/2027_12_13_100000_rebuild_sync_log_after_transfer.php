<?php

use App\Platform\CompanyTransfer;
use Illuminate\Database\Migrations\Migration;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Installations chez un client qui ont importé une société avant la 0.99.111 : le journal de synchronisation
 * n'avait pas été recréé, les appareils ne recevaient donc pas les fiches importées. On le complète pour
 * chaque entité qui a des fiches mais aucune ligne de journal.
 */
return new class extends Migration
{
    public function up(): void
    {
        if (config('erp.mode') !== 'single' || ! Schema::hasTable('sync_changes')) {
            return;
        }
        foreach (DB::table('companies')->where('status', '!=', 'license')->pluck('id') as $id) {
            CompanyTransfer::rebuildSyncLog((int) $id, true);
        }
    }

    public function down(): void {}
};
