<?php

declare(strict_types=1);

namespace App\Notifications;

use App\Models\UnlockRequest;
use App\Notifications\Apns\ApnsChannel;
use App\Notifications\Apns\ApnsMessage;
use Illuminate\Notifications\Notification;

/**
 * Tells the asking parent the answer, and wakes their phone so it frees the
 * app without being opened.
 */
class UnlockAnsweredNotification extends Notification
{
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
        $name = $this->unlock->approver->firstName();
        $app = $this->unlock->subject();
        $until = $this->unlock->until;

        return new ApnsMessage(
            title: $until !== null
                ? __('blocking.approved_title', ['name' => $name, 'minutes' => $this->minutes()], self::LOCALE)
                : __('blocking.denied_title', ['name' => $name], self::LOCALE),
            body: $until !== null
                ? __('blocking.approved_body', ['app' => $app, 'time' => $until->copy()->setTimezone(config('app.timezone'))->format('g:i a')], self::LOCALE)
                : __('blocking.denied_body', ['app' => $app], self::LOCALE),
            url: config('site.app_scheme').'://bloqueo',
            threadId: 'unlock',
            wakesApp: true,
        );
    }

    private function minutes(): string
    {
        $minutes = (int) round(($this->unlock->answered_at ?? now())->diffInMinutes($this->unlock->until));

        return $minutes >= 60 && $minutes % 60 === 0
            ? trans_choice('blocking.hours', intdiv($minutes, 60), ['count' => intdiv($minutes, 60)], self::LOCALE)
            : trans_choice('blocking.minutes', $minutes, ['count' => $minutes], self::LOCALE);
    }
}
