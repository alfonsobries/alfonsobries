<?php

declare(strict_types=1);

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::table('piggy_entries', function (Blueprint $table): void {
            $table->string('place', 20)->default('parents');
        });
    }

    public function down(): void
    {
        Schema::table('piggy_entries', function (Blueprint $table): void {
            $table->dropColumn('place');
        });
    }
};
