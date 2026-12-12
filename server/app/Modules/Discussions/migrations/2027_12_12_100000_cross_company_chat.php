<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * Messagerie entre entreprises. Sur chaque serveur : les employés que l'administrateur y a ouverts (users.xchat).
 * Sur la plateforme Yomara (relais) : annuaire des personnes joignables, conversations privées et messages.
 */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasColumn('users', 'xchat')) {
            Schema::table('users', fn (Blueprint $t) => $t->boolean('xchat')->default(false));
        }
        Schema::create('xc_members', function (Blueprint $t) {
            $t->id();
            $t->string('origin_type', 10); // company (société de la plateforme), license (installation chez un client)
            $t->unsignedBigInteger('origin_id');
            $t->unsignedBigInteger('local_user_id');
            $t->string('company_name', 160);
            $t->string('name', 160);
            $t->string('job_title', 120)->nullable();
            $t->boolean('active')->default(true)->index();
            $t->timestamp('last_seen_at')->nullable();
            $t->timestamps();
            $t->unique(['origin_type', 'origin_id', 'local_user_id']);
        });
        Schema::create('xc_conversations', function (Blueprint $t) {
            $t->uuid('id')->primary();
            $t->unsignedBigInteger('a_member_id')->index(); // a < b
            $t->unsignedBigInteger('b_member_id')->index();
            $t->unsignedBigInteger('a_read_id')->default(0);
            $t->unsignedBigInteger('b_read_id')->default(0);
            $t->timestamp('last_message_at')->nullable()->index();
            $t->string('last_text', 200)->nullable();
            $t->timestamps();
            $t->unique(['a_member_id', 'b_member_id']);
        });
        Schema::create('xc_messages', function (Blueprint $t) {
            $t->id();
            $t->uuid('conversation_id')->index();
            $t->unsignedBigInteger('member_id');
            $t->text('body');
            $t->timestamp('created_at')->nullable();
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('xc_messages');
        Schema::dropIfExists('xc_conversations');
        Schema::dropIfExists('xc_members');
        if (Schema::hasColumn('users', 'xchat')) {
            Schema::table('users', fn (Blueprint $t) => $t->dropColumn('xchat'));
        }
    }
};
