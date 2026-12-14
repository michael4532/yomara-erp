<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/** Identifiant externe stable d'un prospect (référence du site d'origine : LEAD-…, INS-…, EXP-12) : pas de doublon, retours par webhook. */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasColumn('crm_leads', 'external_ref')) {
            Schema::table('crm_leads', function (Blueprint $t) {
                $t->string('external_ref', 64)->nullable();
                $t->index(['company_id', 'external_ref']);
            });
        }
    }

    public function down(): void
    {
        if (Schema::hasColumn('crm_leads', 'external_ref')) {
            Schema::table('crm_leads', function (Blueprint $t) {
                $t->dropIndex(['company_id', 'external_ref']);
                $t->dropColumn('external_ref');
            });
        }
    }
};
