<?php

declare(strict_types=1);

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::create('wallet_documents', function (Blueprint $table): void {
            $table->id();
            $table->string('kind', 20);
            $table->string('holder', 20);
            $table->text('details')->nullable();
            $table->string('reminded_stage', 20)->nullable();
            $table->timestamps();
            $table->unique(['kind', 'holder']);
        });

        Schema::create('wallet_files', function (Blueprint $table): void {
            $table->id();
            $table->foreignId('wallet_document_id')->constrained()->cascadeOnDelete();
            $table->string('mime_type', 60);
            $table->string('path');
            $table->timestamps();
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('wallet_files');
        Schema::dropIfExists('wallet_documents');
    }
};
