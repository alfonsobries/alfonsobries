<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::table('phone_reports', function (Blueprint $table) {
            $table->dropConstrainedForeignId('reviewed_by');
            $table->dropColumn('status');
        });
    }

    public function down(): void
    {
        Schema::table('phone_reports', function (Blueprint $table) {
            $table->string('status')->default('confirmed');
            $table->foreignId('reviewed_by')->nullable()->constrained('users')->nullOnDelete();
        });
    }
};
