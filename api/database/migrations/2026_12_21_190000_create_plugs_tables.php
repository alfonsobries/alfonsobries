<?php

declare(strict_types=1);

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('plug_accounts', function (Blueprint $table): void {
            $table->id();
            $table->string('provider', 20)->unique();
            $table->text('session')->nullable();
            $table->timestamps();
        });

        Schema::create('plug_settings', function (Blueprint $table): void {
            $table->string('plug', 100)->primary();
            $table->string('icon', 40)->nullable();
            $table->boolean('off_when_away')->default(false);
            $table->string('away_state', 10)->nullable();
            $table->boolean('timer_on')->nullable();
            $table->dateTime('timer_at')->nullable();
            $table->timestamps();
        });

        Schema::create('plug_rules', function (Blueprint $table): void {
            $table->id();
            $table->string('plug', 100)->index();
            $table->json('weekdays');
            $table->unsignedSmallInteger('on_minute')->nullable();
            $table->unsignedSmallInteger('off_minute')->nullable();
            $table->boolean('is_enabled')->default(true);
            $table->dateTime('handled_at');
            $table->timestamps();
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('plug_rules');
        Schema::dropIfExists('plug_settings');
        Schema::dropIfExists('plug_accounts');
    }
};
