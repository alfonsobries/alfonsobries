<?php

declare(strict_types=1);

namespace App\Notifications;

use App\Notifications\Apns\ApnsChannel;
use App\Notifications\Apns\ApnsMessage;
use Illuminate\Bus\Queueable;
use Illuminate\Contracts\Queue\ShouldQueue;
use Illuminate\Notifications\Notification;

/** Wakes a parent's phone, without showing anything, to read their routine again. */
class RoutineChangedNotification extends Notification implements ShouldQueue
{
    use Queueable;

    /**
     * @return array<int, class-string>
     */
    public function via(object $notifiable): array
    {
        return [ApnsChannel::class];
    }

    public function toApns(object $notifiable): ApnsMessage
    {
        return ApnsMessage::silent();
    }
}
