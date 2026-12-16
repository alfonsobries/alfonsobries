<?php

declare(strict_types=1);

namespace App\Events;

use App\Models\HomeMessage;
use Illuminate\Broadcasting\InteractsWithSockets;
use Illuminate\Broadcasting\PrivateChannel;
use Illuminate\Contracts\Broadcasting\ShouldBroadcastNow;
use Illuminate\Foundation\Events\Dispatchable;

/**
 * A piece of an answer while it is being written. `offset` is where the piece
 * starts, counted in UTF-16 units, so a listener can tell when it missed one
 * and fetch the message instead of showing a text with a hole in it.
 */
class HomeMessageStreamed implements ShouldBroadcastNow
{
    use Dispatchable, InteractsWithSockets;

    public function __construct(
        public readonly HomeMessage $message,
        public readonly int $offset,
        public readonly string $delta,
        public readonly ?string $activity = null,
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
        return 'home.message.streamed';
    }

    /**
     * @return array{id: int, offset: int, delta: string, activity: string|null}
     */
    public function broadcastWith(): array
    {
        return [
            'id' => $this->message->id,
            'offset' => $this->offset,
            'delta' => $this->delta,
            'activity' => $this->activity,
        ];
    }
}
