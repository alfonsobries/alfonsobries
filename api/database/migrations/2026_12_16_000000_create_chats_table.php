<?php

declare(strict_types=1);

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

return new class extends Migration
{
    /**
     * Splits the single home thread into many chats. Everything written so far
     * becomes each person's main chat, the one Telegram keeps writing to.
     */
    public function up(): void
    {
        Schema::create('chats', function (Blueprint $table) {
            $table->id();
            $table->uuid()->unique();
            $table->foreignId('user_id')->constrained()->cascadeOnDelete();
            $table->string('title', 80)->nullable();
            $table->boolean('is_main')->default(false);
            $table->timestamp('last_message_at')->nullable();
            $table->timestamps();
            $table->softDeletes();
            $table->index(['user_id', 'last_message_at']);
        });

        Schema::table('home_messages', function (Blueprint $table) {
            $table->foreignId('chat_id')->nullable()->after('user_id')->constrained()->cascadeOnDelete();
            $table->index(['chat_id', 'id']);
        });

        DB::table('home_messages')
            ->selectRaw('user_id, min(created_at) as started_at, max(created_at) as last_at')
            ->groupBy('user_id')
            ->get()
            ->each(function (object $thread): void {
                $chatId = DB::table('chats')->insertGetId([
                    'uuid' => (string) Str::uuid7(),
                    'user_id' => $thread->user_id,
                    'title' => 'Gastos',
                    'is_main' => true,
                    'last_message_at' => $thread->last_at,
                    'created_at' => $thread->started_at,
                    'updated_at' => $thread->last_at,
                ]);

                DB::table('home_messages')->where('user_id', $thread->user_id)->update(['chat_id' => $chatId]);
            });
    }

    public function down(): void
    {
        Schema::table('home_messages', function (Blueprint $table) {
            $table->dropConstrainedForeignId('chat_id');
        });

        Schema::dropIfExists('chats');
    }
};
