<?php

declare(strict_types=1);

namespace App\Notifications\Apns;

use App\Models\DeviceToken;
use Firebase\JWT\JWT;
use Illuminate\Http\Client\Response;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\Http;

/**
 * Talks to Apple's push service over HTTP/2 with the team's signing key.
 */
class ApnsClient
{
    /** Apple rejects tokens over an hour old, and new ones made too often. */
    private const TOKEN_MINUTES = 45;

    private const HOSTS = [
        'production' => 'https://api.push.apple.com',
        'development' => 'https://api.sandbox.push.apple.com',
    ];

    public function isConfigured(): bool
    {
        return filled(config('services.apns.key_id')) && filled(config('services.apns.private_key'));
    }

    public function send(DeviceToken $device, ApnsMessage $message): Response
    {
        $host = self::HOSTS[$device->apns_environment] ?? self::HOSTS['production'];

        return Http::withToken($this->token(), 'bearer')
            ->withHeaders([
                'apns-topic' => (string) config('services.apple.client_id'),
                // Apple refuses a silent push sent as urgent.
                'apns-push-type' => $message->isSilent() ? 'background' : 'alert',
                'apns-priority' => $message->isSilent() ? '5' : '10',
            ])
            ->withOptions(['version' => 2.0])
            ->timeout(15)
            ->post("{$host}/3/device/{$device->apns_token}", $message->toPayload());
    }

    private function token(): string
    {
        $keyId = (string) config('services.apns.key_id');

        return Cache::remember("apns:token:{$keyId}", now()->addMinutes(self::TOKEN_MINUTES), fn (): string => JWT::encode(
            ['iss' => (string) config('services.apple.team_id'), 'iat' => now()->timestamp],
            (string) base64_decode((string) config('services.apns.private_key'), true),
            'ES256',
            $keyId,
        ));
    }
}
