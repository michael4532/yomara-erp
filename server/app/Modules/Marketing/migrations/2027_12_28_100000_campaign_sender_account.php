<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/** Campagne e-mail envoyée depuis une boîte YoMail de l'utilisateur (sinon : adresse d'envoi par défaut de la société). */
return new class extends Migration
{
    public function up(): void
    {
        Schema::table('mk_campaigns', function (Blueprint $t) {
            if (! Schema::hasColumn('mk_campaigns', 'sender_account_id')) {
                $t->unsignedBigInteger('sender_account_id')->nullable();
            }
            if (! Schema::hasColumn('mk_campaigns', 'resume_at')) {
                $t->timestamp('resume_at')->nullable(); // cadence d'une boîte personnelle atteinte : reprise à cette heure
            }
        });
    }

    public function down(): void
    {
        Schema::table('mk_campaigns', function (Blueprint $t) {
            $t->dropColumn(['sender_account_id', 'resume_at']);
        });
    }
};
