<?php

declare(strict_types=1);

namespace App\Services;

use App\Models\User;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Str;

/** Codes waiting for a parent's approval. They live ten minutes and work once. */
class DeviceLinks
{
    public const int MINUTES = 10;

    /** Without the characters that read alike on a screen. */
    private const string ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';

    private const int LENGTH = 8;

    /**
     * @return array{code: string, secret: string, expires_at: string}
     */
    public function open(string $name): array
    {
        $secret = Str::random(48);
        $expiresAt = now()->addMinutes(self::MINUTES);

        do {
            $code = $this->code();
            $link = ['name' => $name, 'secret' => hash('sha256', $secret), 'user_id' => null, 'expires_at' => $expiresAt->getTimestamp()];
        } while (! Cache::add($this->key($code), $link, $expiresAt));

        return ['code' => $code, 'secret' => $secret, 'expires_at' => $expiresAt->toIso8601String()];
    }

    /**
     * @return array{name: string, secret: string, user_id: int|null, expires_at: int}|null
     */
    public function find(string $code): ?array
    {
        return Cache::get($this->key($code));
    }

    /** False when the code expired or somebody already approved it. */
    public function approve(string $code, User $user): bool
    {
        return (bool) Cache::lock($this->key($code).':lock', 5)->block(5, function () use ($code, $user): bool {
            $link = $this->find($code);

            if ($link === null || $link['user_id'] !== null) {
                return false;
            }

            return Cache::put($this->key($code), [...$link, 'user_id' => $user->id], now()->setTimestamp($link['expires_at']));
        });
    }

    /**
     * @return array{name: string, user: User|null}|null The user is missing until the approval.
     */
    public function claim(string $code, string $secret): ?array
    {
        return Cache::lock($this->key($code).':lock', 5)->block(5, function () use ($code, $secret): ?array {
            $link = $this->find($code);

            if ($link === null || ! hash_equals($link['secret'], hash('sha256', $secret))) {
                return null;
            }

            if ($link['user_id'] === null) {
                return ['name' => $link['name'], 'user' => null];
            }

            Cache::forget($this->key($code));
            $user = User::query()->find($link['user_id']);

            return $user === null ? null : ['name' => $link['name'], 'user' => $user];
        });
    }

    private function code(): string
    {
        $code = '';

        for ($i = 0; $i < self::LENGTH; $i++) {
            $code .= self::ALPHABET[random_int(0, strlen(self::ALPHABET) - 1)];
        }

        return $code;
    }

    private function key(string $code): string
    {
        return 'device-link:'.strtoupper($code);
    }
}
