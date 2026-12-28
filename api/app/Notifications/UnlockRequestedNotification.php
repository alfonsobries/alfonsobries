<?php

declare(strict_types=1);

namespace App\Notifications;

use App\Models\UnlockRequest;
use App\Notifications\Apns\ApnsChannel;
use App\Notifications\Apns\ApnsMessage;
use App\Notifications\Concerns\SaysMinutes;
use Illuminate\Notifications\Notification;

/** Tells a parent the other one is asking for time on a blocked app. */
class UnlockRequestedNotification extends Notification
{
    use SaysMinutes;

    /** The language the household reads notifications in. */
    private const LOCALE = 'es';

    public function __construct(public readonly UnlockRequest $unlock) {}

    /**
     * @return array<int, class-string>
     */
    public function via(object $notifiable): array
    {
        return [ApnsChannel::class];
    }

    public function toApns(object $notifiable): ApnsMessage
    {
        $asked = ['name' => $this->unlock->requester->firstName(), 'app' => $this->unlock->subject()];
        $minutes = $this->unlock->minutes;

        return new ApnsMessage(
            title: $minutes === null
                ? __('blocking.requested_title', $asked, self::LOCALE)
                : __('blocking.requested_title_minutes', [...$asked, 'minutes' => $this->duration($minutes, self::LOCALE)], self::LOCALE),
            body: $this->unlock->message ?? __('blocking.requested_body', [], self::LOCALE),
            url: config('site.app_scheme').'://permiso/'.$this->unlock->id,
            threadId: 'unlock',
        );
    }
}
