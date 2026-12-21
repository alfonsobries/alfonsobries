<?php

declare(strict_types=1);

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('routines', function (Blueprint $table): void {
            $table->id();
            $table->foreignId('user_id')->constrained()->cascadeOnDelete();
            $table->string('name', 40);
            $table->text('settings')->nullable();
            $table->timestamps();
            $table->unique(['user_id', 'name']);
        });

        Schema::create('routine_days', function (Blueprint $table): void {
            $table->id();
            $table->foreignId('routine_id')->constrained()->cascadeOnDelete();
            $table->string('day', 10);
            $table->unsignedSmallInteger('start_minutes')->nullable();
            $table->boolean('is_seen')->default(false);
            $table->dateTime('started_at')->nullable();
            $table->string('outcome', 20)->nullable();
            $table->string('reason', 20)->nullable();
            $table->dateTime('finished_at')->nullable();
            $table->timestamps();
            $table->unique(['routine_id', 'day']);
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('routine_days');
        Schema::dropIfExists('routines');
    }
};
