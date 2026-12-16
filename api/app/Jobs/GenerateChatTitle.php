<?php

declare(strict_types=1);

namespace App\Jobs;

use App\AI\ChatTitler;
use App\Events\ChatUpdated;
use App\Models\Chat;
use App\Models\HomeMessage;
use Illuminate\Contracts\Queue\ShouldQueue;
use Illuminate\Foundation\Queue\Queueable;
use Illuminate\Support\Str;
use Laravel\Ai\Enums\Lab;

class GenerateChatTitle implements ShouldQueue
{
    use Queueable;

    private const MAX_LENGTH = 60;

    public int $timeout = 45;

    public int $tries = 2;

    public function __construct(public Chat $chat) {}

    public function handle(): void
    {
        $opening = $this->chat->messages()
            ->with('media')
            ->where('status', HomeMessage::STATUS_COMPLETED)
            ->oldest('id')
            ->limit(2)
            ->get()
            ->map(fn (HomeMessage $message): string => sprintf(
                '%s: %s',
                $message->role,
                Str::limit($message->spokenText() ?: '[photo]', 600),
            ))
            ->implode("\n");

        if ($opening === '') {
            return;
        }

        $response = (new ChatTitler)->prompt(
            $opening,
            [],
            Lab::from((string) config('site.chat_titler.provider')),
            (string) config('site.chat_titler.model'),
            30,
        );

        $title = Str::limit(trim(Str::squish($response->text), " \t\"'“”«»."), self::MAX_LENGTH, '');

        // Someone may have named it by hand in the meantime.
        if ($title === '' || Chat::whereKey($this->chat->id)->whereNull('title')->update(['title' => $title]) === 0) {
            return;
        }

        ChatUpdated::dispatch($this->chat->refresh());
    }
}
