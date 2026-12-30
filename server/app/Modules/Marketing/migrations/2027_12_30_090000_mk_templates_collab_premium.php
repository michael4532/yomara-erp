<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * Marketing : collègues ajoutés à un modèle (e-mail, SMS, WhatsApp) pour le modifier, catégorie pour classer et filtrer,
 * modèle premium acheté d'origine, et lien campagne → modèle (le modèle modifié met à jour ses campagnes non envoyées).
 */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasColumn('mk_templates', 'collaborators')) {
            Schema::table('mk_templates', fn (Blueprint $b) => $b->json('collaborators')->nullable());
        }
        if (! Schema::hasColumn('mk_templates', 'category')) {
            Schema::table('mk_templates', fn (Blueprint $b) => $b->string('category', 60)->nullable());
        }
        if (! Schema::hasColumn('mk_templates', 'premium_key')) {
            Schema::table('mk_templates', fn (Blueprint $b) => $b->string('premium_key', 60)->nullable()->index());
        }
        if (! Schema::hasColumn('mk_campaigns', 'template_id')) {
            Schema::table('mk_campaigns', fn (Blueprint $b) => $b->unsignedBigInteger('template_id')->nullable()->index());
        }
    }

    public function down(): void
    {
        if (Schema::hasColumn('mk_templates', 'collaborators')) {
            Schema::table('mk_templates', fn (Blueprint $b) => $b->dropColumn(['collaborators', 'category', 'premium_key']));
        }
        if (Schema::hasColumn('mk_campaigns', 'template_id')) {
            Schema::table('mk_campaigns', fn (Blueprint $b) => $b->dropColumn('template_id'));
        }
    }
};
