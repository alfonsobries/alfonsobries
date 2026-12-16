<?php

declare(strict_types=1);

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

return new class extends Migration
{
    public function up(): void
    {
        Schema::table('device_tokens', function (Blueprint $table) {
            $table->string('expo_token')->nullable()->change();
            $table->string('apns_token', 200)->nullable()->unique()->after('expo_token');
            $table->string('apns_environment', 20)->nullable()->after('apns_token');
        });
    }

    public function down(): void
    {
        Schema::table('device_tokens', function (Blueprint $table) {
            $table->dropUnique(['apns_token']);
            $table->dropColumn(['apns_token', 'apns_environment']);
        });
    }
};
