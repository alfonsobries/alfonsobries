<?php

declare(strict_types=1);

namespace App\Notifications;

use App\Notifications\Apns\ApnsChannel;
use App\Notifications\Apns\ApnsMessage;
use Illuminate\Notifications\Notification;

/** Tells the parents a plug could not be switched at its hour. */
class PlugMissedNotification extends Notification
{
    /** The language the household reads notifications in. */
    private const string LOCALE = 'es';

    public function __construct(public readonly ?string $name, public readonly bool $on) {}

    /** @return array<int, class-string> */
    public function via(object $notifiable): array
    {
        return [ApnsChannel::class];
    }

    public function toApns(object $notifiable): ApnsMessage
    {
        return new ApnsMessage(
            title: __($this->on ? 'plugs.missed_on_title' : 'plugs.missed_off_title', [], self::LOCALE),
            body: __('plugs.missed_body', ['name' => $this->name ?? __('plugs.a_plug', [], self::LOCALE)], self::LOCALE),
            url: config('site.app_scheme').'://conectores',
            threadId: 'plugs',
        );
    }
}
