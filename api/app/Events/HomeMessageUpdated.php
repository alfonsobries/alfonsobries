<?php

namespace App\Events;

use App\Models\HomeMessage;
use Illuminate\Broadcasting\InteractsWithSockets;
use Illuminate\Broadcasting\PrivateChannel;
use Illuminate\Contracts\Broadcasting\ShouldBroadcast;
use Illuminate\Foundation\Events\Dispatchable;
use Illuminate\Queue\SerializesModels;

/**
 * A home chat message was created or settled, from the app, from Telegram,
 * or the assistant finishing its answer, so every open screen of that person
 * shows it without polling.
 */
class HomeMessageUpdated implements ShouldBroadcast
{
    use Dispatchable, InteractsWithSockets, SerializesModels;

    /**
     * The socket server drops messages over 10 KB, envelope included.
     */
    private const MAX_PAYLOAD_BYTES = 8_000;

    public function __construct(
        public HomeMessage $message,
    ) {}

    /**
     * @return array<int, PrivateChannel>
     */
    public function broadcastOn(): array
    {
        return [new PrivateChannel('home.'.$this->message->user_id)];
    }

    public function broadcastAs(): string
    {
        return 'home.message';
    }

    /**
     * @return array<string, mixed>
     */
    public function broadcastWith(): array
    {
        $payload = $this->message->toApiPayload();

        if (strlen((string) json_encode($payload)) <= self::MAX_PAYLOAD_BYTES) {
            return $payload;
        }

        // Listeners fetch the message when it says it was cut.
        return [...$payload, 'content' => null, 'transcript' => null, 'truncated' => true];
    }
}
