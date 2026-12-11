<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/** Sites externes reliés à l'ERP : visites, pages, provenance, formulaires reçus. */
return new class extends Migration
{
    public function up(): void
    {
        Schema::create('sc_sites', function (Blueprint $t) {
            $t->id();
            $t->foreignId('company_id')->index();
            $t->string('name', 160);
            $t->string('domain', 190);
            $t->string('public_key', 40)->unique();
            $t->string('secret', 64);
            $t->boolean('active')->default(true);
            $t->boolean('capture_forms')->default(true);
            $t->boolean('forms_to_crm')->default(true);
            $t->timestamp('last_hit_at')->nullable();
            $t->timestamp('last_form_at')->nullable();
            $t->timestamps();
        });
        Schema::create('sc_hits', function (Blueprint $t) {
            $t->id();
            $t->foreignId('company_id');
            $t->unsignedBigInteger('site_id');
            $t->date('day');
            $t->string('path', 500);
            $t->string('title', 255)->nullable();
            $t->string('referrer', 190)->nullable();
            $t->string('visitor', 32)->nullable();
            $t->boolean('new_visitor')->default(false);
            $t->string('device', 10)->nullable();
            $t->string('country', 2)->nullable();
            $t->string('utm_source', 100)->nullable();
            $t->string('utm_campaign', 150)->nullable();
            $t->timestamp('created_at')->nullable();
            $t->index(['site_id', 'day']);
            $t->index(['company_id', 'day']);
        });
        Schema::create('sc_forms', function (Blueprint $t) {
            $t->id();
            $t->foreignId('company_id')->index();
            $t->unsignedBigInteger('site_id')->index();
            $t->string('form', 120)->nullable();
            $t->string('page', 500)->nullable();
            $t->string('name', 160)->nullable();
            $t->string('email', 190)->nullable();
            $t->string('phone', 40)->nullable();
            $t->string('subject', 190)->nullable();
            $t->text('message')->nullable();
            $t->json('data')->nullable();
            $t->string('source', 10)->default('script'); // script, api
            $t->string('status', 10)->default('new'); // new, handled, spam
            $t->string('lead_id', 64)->nullable();
            $t->unsignedBigInteger('handled_by')->nullable();
            $t->timestamp('handled_at')->nullable();
            $t->timestamps();
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('sc_forms');
        Schema::dropIfExists('sc_hits');
        Schema::dropIfExists('sc_sites');
    }
};
