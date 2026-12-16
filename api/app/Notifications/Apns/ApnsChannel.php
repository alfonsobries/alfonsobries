<?php

declare(strict_types=1);

namespace App\Notifications\Apns;

use App\Models\DeviceToken;
use Illuminate\Notifications\Notification;
use RuntimeException;
use Throwable;

class ApnsChannel
{
    /** What Apple answers when the app is no longer on that phone. */
    private const GONE = ['BadDeviceToken', 'DeviceTokenNotForTopic', 'Unregistered'];

    public function __construct(private readonly ApnsClient $client) {}

    public function send(object $notifiable, Notification $notification): void
    {
        if (! $this->client->isConfigured() || ! method_exists($notification, 'toApns')) {
            return;
        }

        /** @var iterable<DeviceToken> $devices */
        $devices = $notifiable->routeNotificationFor('apns', $notification) ?? [];

        foreach ($devices as $device) {
            $this->deliver($device, $notification->toApns($notifiable));
        }
    }

    private function deliver(DeviceToken $device, ApnsMessage $message): void
    {
        try {
            $response = $this->client->send($device, $message);
        } catch (Throwable $exception) {
            report($exception);

            return;
        }

        if ($response->successful()) {
            return;
        }

        $reason = (string) $response->json('reason');

        if (in_array($reason, self::GONE, true)) {
            $device->delete();

            return;
        }

        report(new RuntimeException("Apple refused a push notification: {$response->status()} {$reason}"));
    }
}
