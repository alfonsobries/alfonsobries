<?php

declare(strict_types=1);

namespace App\Events;

use Illuminate\Broadcasting\InteractsWithSockets;
use Illuminate\Broadcasting\PrivateChannel;
use Illuminate\Contracts\Broadcasting\ShouldBroadcast;
use Illuminate\Foundation\Events\Dispatchable;

/** The wallet changed. Carries no payload: listeners refetch what they show. */
class WalletChanged implements ShouldBroadcast
{
    use Dispatchable, InteractsWithSockets;

    /**
     * @return array<int, PrivateChannel>
     */
    public function broadcastOn(): array
    {
        return [new PrivateChannel('wallet')];
    }

    public function broadcastAs(): string
    {
        return 'wallet.changed';
    }
}
