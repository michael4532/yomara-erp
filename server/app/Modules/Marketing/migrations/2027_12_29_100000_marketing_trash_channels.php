<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * Marketing : corbeille des campagnes et des modèles (30 jours avant suppression définitive),
 * canaux autorisés par contact (ex. « SMS uniquement ») et canal principal d'une liste.
 */
return new class extends Migration
{
    public function up(): void
    {
        foreach (['mk_campaigns', 'mk_templates'] as $t) {
            if (! Schema::hasColumn($t, 'deleted_at')) {
                Schema::table($t, fn (Blueprint $b) => $b->timestamp('deleted_at')->nullable()->index());
            }
        }
        if (! Schema::hasColumn('mk_contacts', 'channels')) {
            Schema::table('mk_contacts', fn (Blueprint $b) => $b->string('channels', 40)->nullable());
        }
        if (! Schema::hasColumn('mk_lists', 'channel')) {
            Schema::table('mk_lists', fn (Blueprint $b) => $b->string('channel', 10)->nullable());
        }
    }

    public function down(): void
    {
        foreach (['mk_campaigns', 'mk_templates'] as $t) {
            Schema::table($t, fn (Blueprint $b) => $b->dropColumn('deleted_at'));
        }
        Schema::table('mk_contacts', fn (Blueprint $b) => $b->dropColumn('channels'));
        Schema::table('mk_lists', fn (Blueprint $b) => $b->dropColumn('channel'));
    }
};
