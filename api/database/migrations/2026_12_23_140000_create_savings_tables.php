<?php

declare(strict_types=1);

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('savings_goals', function (Blueprint $table): void {
            $table->id();
            $table->string('name', 60);
            $table->decimal('total', 12, 2);
            $table->date('starts_on');
            $table->date('due_on');
            $table->timestamps();
        });

        Schema::create('savings_accounts', function (Blueprint $table): void {
            $table->id();
            $table->foreignId('savings_goal_id')->constrained()->cascadeOnDelete();
            $table->string('name', 40);
            // A family member key, or null for an account both of them use.
            $table->string('owner', 20)->nullable();
            $table->timestamps();
        });

        Schema::create('savings_entries', function (Blueprint $table): void {
            $table->id();
            $table->foreignId('savings_account_id')->constrained()->cascadeOnDelete();
            $table->foreignId('user_id')->nullable()->constrained()->nullOnDelete();
            // Negative when the money was taken out.
            $table->decimal('amount', 12, 2);
            $table->string('note', 200)->nullable();
            $table->date('happened_on')->index();
            $table->timestamps();
        });

        Schema::create('savings_payments', function (Blueprint $table): void {
            $table->id();
            $table->foreignId('savings_goal_id')->constrained()->cascadeOnDelete();
            $table->string('name', 80);
            $table->decimal('amount', 12, 2);
            $table->string('method', 40)->nullable();
            $table->date('paid_on');
            $table->timestamps();
        });

        Schema::create('savings_documents', function (Blueprint $table): void {
            $table->id();
            $table->foreignId('savings_goal_id')->constrained()->cascadeOnDelete();
            $table->foreignId('savings_payment_id')->nullable()->constrained()->cascadeOnDelete();
            $table->string('name', 80);
            $table->string('mime_type', 60);
            $table->string('path');
            $table->timestamps();
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('savings_documents');
        Schema::dropIfExists('savings_payments');
        Schema::dropIfExists('savings_entries');
        Schema::dropIfExists('savings_accounts');
        Schema::dropIfExists('savings_goals');
    }
};
