<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

// Ventes rangées par projet de contacts (SELAB Livestock Show, Parlons Élevage…) : chiffre d'affaires séparé
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasColumn('trade_documents', 'ct_project_id')) {
            Schema::table('trade_documents', function (Blueprint $t) {
                $t->uuid('ct_project_id')->nullable()->index();
            });
        }
        if (Schema::hasTable('ev_events') && ! Schema::hasColumn('ev_events', 'ct_project_id')) {
            Schema::table('ev_events', fn (Blueprint $t) => $t->uuid('ct_project_id')->nullable());
        }
        if (! Schema::hasColumn('users', 'contact_excluded_project_ids')) {
            Schema::table('users', fn (Blueprint $t) => $t->json('contact_excluded_project_ids')->nullable());
        }
        if (! Schema::hasColumn('partners', 'hidden_user_ids')) {
            Schema::table('partners', fn (Blueprint $t) => $t->json('hidden_user_ids')->nullable());
        }
        // Ventes déjà saisies : rangées dans le projet du client quand il n'en a qu'un
        foreach (DB::table('partners')->whereNotNull('project_ids')->get(['id', 'project_ids']) as $p) {
            $ids = (array) json_decode((string) $p->project_ids, true);
            if (count($ids) === 1) {
                DB::table('trade_documents')->where('partner_id', $p->id)->whereNull('ct_project_id')->update(['ct_project_id' => $ids[0]]);
            }
        }
    }

    public function down(): void
    {
        Schema::table('trade_documents', fn (Blueprint $t) => $t->dropColumn('ct_project_id'));
    }
};
