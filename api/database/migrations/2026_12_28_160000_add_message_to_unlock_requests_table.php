<?php

declare(strict_types=1);

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::table('unlock_requests', function (Blueprint $table): void {
            $table->string('message', 200)->nullable()->after('minutes');
        });
    }

    public function down(): void
    {
        Schema::table('unlock_requests', function (Blueprint $table): void {
            $table->dropColumn('message');
        });
    }
};
