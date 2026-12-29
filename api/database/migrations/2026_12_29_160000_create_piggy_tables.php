<?php

declare(strict_types=1);

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('piggy_wishes', function (Blueprint $table): void {
            $table->id();
            $table->string('child', 20)->index();
            $table->string('name', 40);
            $table->string('emoji', 32);
            $table->unsignedInteger('price');
            // The one they are saving for the most.
            $table->boolean('is_main')->default(false);
            $table->string('picture')->nullable();
            $table->timestamps();
        });

        Schema::create('piggy_entries', function (Blueprint $table): void {
            $table->id();
            // Made by the phone, so sending the same movement twice counts once.
            $table->uuid('key')->unique();
            $table->string('child', 20)->index();
            $table->foreignId('user_id')->nullable()->constrained()->nullOnDelete();
            // The wish it bought.
            $table->foreignId('piggy_wish_id')->nullable()->constrained()->nullOnDelete();
            // Whole pesos, negative when the money was taken out.
            $table->integer('amount');
            $table->string('emoji', 32);
            $table->string('note', 80)->nullable();
            $table->date('happened_on');
            $table->timestamps();
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('piggy_entries');
        Schema::dropIfExists('piggy_wishes');
    }
};
