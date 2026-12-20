<?php

declare(strict_types=1);

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('unlock_requests', function (Blueprint $table) {
            $table->id();
            $table->foreignId('requester_id')->constrained('users')->cascadeOnDelete();
            $table->foreignId('approver_id')->constrained('users')->cascadeOnDelete();
            $table->string('group_name', 80);
            $table->string('app_name', 80)->nullable();
            $table->string('status', 10)->default('pending');
            $table->timestamp('until')->nullable();
            $table->timestamp('answered_at')->nullable();
            $table->timestamp('expires_at');
            $table->timestamps();

            $table->index(['approver_id', 'status']);
            $table->index(['requester_id', 'created_at']);
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('unlock_requests');
    }
};
