<?php

declare(strict_types=1);

namespace App\Notifications;

use App\Notifications\Apns\ApnsChannel;
use App\Notifications\Apns\ApnsMessage;
use Carbon\CarbonImmutable;
use Illuminate\Notifications\Notification;

/** Asks a parent, as the month closes, for the savings they have not recorded. */
class SavingsReminderNotification extends Notification
{
    /** The language the household reads notifications in. */
    private const string LOCALE = 'es';

    public function __construct(
        public readonly float $savedThisMonth,
        public readonly float $monthly,
        public readonly float $remaining,
        public readonly CarbonImmutable $dueOn,
    ) {}

    /** @return array<int, class-string> */
    public function via(object $notifiable): array
    {
        return [ApnsChannel::class];
    }

    public function toApns(object $notifiable): ApnsMessage
    {
        return new ApnsMessage(
            title: __('savings.reminder_title', [], self::LOCALE),
            body: __('savings.reminder_body', [
                'saved' => $this->money($this->savedThisMonth),
                'monthly' => $this->money($this->monthly),
                'remaining' => $this->money($this->remaining),
                'date' => $this->dueOn->locale(self::LOCALE)->isoFormat('D [de] MMMM [de] YYYY'),
            ], self::LOCALE),
            url: config('site.app_scheme').'://ahorro',
            threadId: 'savings',
        );
    }

    private function money(float $amount): string
    {
        return ($amount < 0 ? '-$' : '$').number_format(abs($amount));
    }
}
