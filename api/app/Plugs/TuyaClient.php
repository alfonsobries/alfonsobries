<?php

declare(strict_types=1);

namespace App\Plugs;

use App\Models\PlugAccount;
use Illuminate\Contracts\Cache\LockTimeoutException;
use Illuminate\Contracts\Cache\Repository as Cache;
use Illuminate\Http\Client\ConnectionException;
use Illuminate\Http\Client\Response;
use Illuminate\Support\Facades\Cache as Locks;
use Illuminate\Support\Facades\Http;
use Illuminate\Support\Str;

/**
 * Client for the cloud behind Smart Life, with the protocol of Tuya's own
 * `tuya-device-sharing-sdk`. The account is linked by scanning a code with
 * Smart Life, so its password is never known here.
 *
 * Every request is encrypted and signed with a key made from the refresh token.
 */
class TuyaClient
{
    /** The public id Home Assistant links Smart Life accounts with; Tuya gives none to personal apps. */
    private const string CLIENT_ID = 'HA_3y9q4ak7g4ephrvke';

    private const string SCHEMA = 'haauthorize';

    private const string LOGIN_URL = 'https://apigw.iotbing.com/v1.0/m/life/home-assistant/qrcode/tokens';

    private const string PROVIDER = 'tuya';

    public function __construct(private readonly Cache $cache) {}

    public function isLinked(): bool
    {
        return $this->account()?->session !== null;
    }

    /** Starts a link. Returns the token that goes in the code Smart Life scans. */
    public function startLink(string $userCode): string
    {
        $answer = $this->answer(fn (): Response => Http::timeout(15)->post(self::LOGIN_URL.'?'.http_build_query([
            'clientid' => self::CLIENT_ID, 'usercode' => $userCode, 'schema' => self::SCHEMA,
        ])));
        $token = $answer['result']['qrcode'] ?? null;

        if (($answer['success'] ?? false) !== true || ! is_string($token) || $token === '') {
            throw new PlugException('Smart Life did not take the user code: '.($answer['msg'] ?? 'no reason'), PlugFailure::BadCode);
        }

        return $token;
    }

    /** Keeps the session once the code was scanned; false while nobody has. */
    public function finishLink(string $token, string $userCode): bool
    {
        $answer = $this->answer(fn (): Response => Http::timeout(15)->get(self::LOGIN_URL.'/'.rawurlencode($token), [
            'clientid' => self::CLIENT_ID, 'usercode' => $userCode,
        ]));
        $result = $answer['result'] ?? null;

        if (($answer['success'] ?? false) !== true || ! is_array($result) || ! isset($result['access_token'], $result['refresh_token'], $result['endpoint'])) {
            return false;
        }

        $endpoint = rtrim((string) $result['endpoint'], '/');

        // The session is sent there from now on.
        if (preg_match('#^https://([a-z0-9-]+\.)+(tuya[a-z]{2}|iotbing)\.com$#', $endpoint) !== 1) {
            throw new PlugException('Smart Life gave an unexpected address.');
        }

        PlugAccount::query()->updateOrCreate(['provider' => self::PROVIDER], ['session' => [
            'user_code' => $userCode,
            'endpoint' => $endpoint,
            'uid' => (string) ($result['uid'] ?? ''),
            'access_token' => (string) $result['access_token'],
            'refresh_token' => (string) $result['refresh_token'],
            'expires_at' => intdiv((int) ($answer['t'] ?? 0), 1000) + (int) ($result['expire_time'] ?? 0),
        ]]);

        return true;
    }

    public function unlink(): void
    {
        PlugAccount::query()->where('provider', self::PROVIDER)->update(['session' => null]);
    }

    /**
     * Every device of every home of the account.
     *
     * @return list<array<string, mixed>>
     */
    public function devices(): array
    {
        /** @var list<string> $homes */
        $homes = $this->cache->remember('plugs.tuya.homes.'.$this->uid(), now()->addMinutes(10), fn (): array => array_map(
            fn (array $home): string => (string) $home['ownerId'],
            array_values(array_filter($this->list('/v1.0/m/life/users/homes'), fn (array $home): bool => isset($home['ownerId']))),
        ));

        return array_merge(...array_map(fn (string $home): array => $this->list('/v1.0/m/life/ha/home/devices', ['homeId' => $home]), $homes));
    }

    /**
     * What each value a device reports means, by code.
     *
     * @return array<string, array<string, mixed>>
     */
    public function ranges(string $device): array
    {
        return $this->cache->remember("plugs.tuya.ranges.{$device}", now()->addDays(30), function () use ($device): array {
            $status = $this->request('GET', "/v1.1/m/life/{$device}/specifications")['status'] ?? [];
            $ranges = [];

            foreach (is_array($status) ? $status : [] as $item) {
                $ranges[(string) $item['code']] = json_decode((string) ($item['values'] ?? '{}'), true) ?: [];
            }

            return $ranges;
        });
    }

    public function command(string $device, string $code, bool $value): void
    {
        $this->request('POST', "/v1.1/m/thing/{$device}/commands", body: ['commands' => [['code' => $code, 'value' => $value]]]);
    }

    private function uid(): string
    {
        return $this->session()['uid'];
    }

    /**
     * @param  array<string, string>  $query
     * @return list<array<string, mixed>>
     */
    private function list(string $path, array $query = []): array
    {
        return array_values(array_filter($this->request('GET', $path, $query), is_array(...)));
    }

    /**
     * @param  array<string, mixed>  $query
     * @param  array<string, mixed>  $body
     * @return array<array-key, mixed>
     */
    private function request(string $method, string $path, array $query = [], array $body = []): array
    {
        $session = $this->freshSession();
        $answer = $this->send($session, $method, $path, $query, $body);

        // The token can end before its time, for example when the clock of either side is off.
        if ($this->isRejected($answer)) {
            $session = $this->freshSession(rejected: $session['access_token']);
            $answer = $this->send($session, $method, $path, $query, $body);

            if ($this->isRejected($answer)) {
                $this->lose($session);
            }
        }

        if (($answer['success'] ?? false) !== true) {
            throw new PlugException(sprintf('Smart Life answered %s: %s', $answer['code'] ?? '?', $answer['msg'] ?? 'no reason'));
        }

        return is_array($answer['result'] ?? null) ? $answer['result'] : [];
    }

    /**
     * @return array{user_code: string, endpoint: string, uid: string, access_token: string, refresh_token: string, expires_at: int}
     */
    private function session(): array
    {
        $session = $this->account()?->session;

        return $session === null ? throw new PlugException('Smart Life is not linked.', PlugFailure::NotLinked) : $session;
    }

    /**
     * Each refresh token works once, so only one process renews it and the rest wait.
     *
     * @return array{user_code: string, endpoint: string, uid: string, access_token: string, refresh_token: string, expires_at: int}
     */
    private function freshSession(?string $rejected = null): array
    {
        $isGood = fn (array $session): bool => $session['access_token'] !== $rejected && now()->getTimestamp() < $session['expires_at'] - 60;
        $session = $this->session();

        if ($isGood($session)) {
            return $session;
        }

        $renew = function () use ($isGood): array {
            $session = $this->session();

            if ($isGood($session)) {
                return $session;
            }

            $answer = $this->send($session, 'GET', '/v1.0/m/token/'.$session['refresh_token']);
            $result = $answer['result'] ?? null;

            if (($answer['success'] ?? false) !== true || ! is_array($result) || ! isset($result['accessToken'], $result['refreshToken'])) {
                $this->lose($session);
            }

            $session = [
                ...$session,
                'uid' => (string) ($result['uid'] ?? $session['uid']),
                'access_token' => (string) $result['accessToken'],
                'refresh_token' => (string) $result['refreshToken'],
                'expires_at' => intdiv((int) ($answer['t'] ?? 0), 1000) + (int) ($result['expireTime'] ?? 0),
            ];
            PlugAccount::query()->where('provider', self::PROVIDER)->firstOrFail()->update(['session' => $session]);

            return $session;
        };

        try {
            return Locks::lock('plugs.tuya.renew', 40)->block(20, $renew);
        } catch (LockTimeoutException $exception) {
            throw new PlugException('Another process is still renewing the session.', previous: $exception);
        }
    }

    /**
     * Forgets a session Smart Life no longer takes, unless it was linked again meanwhile.
     *
     * @param  array{refresh_token: string}  $session
     */
    private function lose(array $session): never
    {
        $current = $this->account()?->session;

        if ($current !== null && $current['refresh_token'] === $session['refresh_token']) {
            $this->unlink();
        }

        throw new PlugException('Smart Life ended the session.', PlugFailure::NotLinked);
    }

    /** @param  array<string, mixed>  $answer */
    private function isRejected(array $answer): bool
    {
        return ($answer['success'] ?? false) !== true
            && (in_array((string) ($answer['code'] ?? ''), ['1004', '1010', '1011', '1012'], true) || str_contains((string) ($answer['msg'] ?? ''), 'sign invalid'));
    }

    /**
     * @param  array{endpoint: string, access_token: string, refresh_token: string}  $session
     * @param  array<string, mixed>  $query
     * @param  array<string, mixed>  $body
     * @return array<string, mixed>
     */
    private function send(array $session, string $method, string $path, array $query = [], array $body = []): array
    {
        $requestId = (string) Str::uuid();
        $hashKey = md5($requestId.$session['refresh_token']);
        $secret = substr(hash_hmac('sha256', $hashKey, $requestId), 0, 16);
        $query = $query === [] ? '' : $this->encrypt($query, $secret);
        $body = $body === [] ? '' : $this->encrypt($body, $secret);

        $signed = [
            'X-appKey' => self::CLIENT_ID,
            'X-requestId' => $requestId,
            'X-time' => (string) now()->getTimestampMs(),
            'X-token' => $session['access_token'],
        ];
        $text = implode('||', array_map(fn (string $name, string $value): string => "{$name}={$value}", array_keys($signed), $signed)).$query.$body;

        $answer = $this->answer(fn (): Response => Http::timeout(15)
            ->withHeaders([...$signed, 'X-sid' => '', 'X-sign' => hash_hmac('sha256', $text, $hashKey)])
            ->send($method, $session['endpoint'].$path, array_filter([
                'query' => $query === '' ? null : ['encdata' => $query],
                'json' => $body === '' ? null : ['encdata' => $body],
            ])));

        if (is_string($answer['result'] ?? null) && $answer['result'] !== '') {
            $answer['result'] = $this->decrypt($answer['result'], $secret);
        }

        return $answer;
    }

    /**
     * @param  callable(): Response  $send
     * @return array<string, mixed>
     */
    private function answer(callable $send): array
    {
        try {
            $response = $send();
        } catch (ConnectionException $exception) {
            throw new PlugException('Smart Life is unreachable.', previous: $exception);
        }

        $answer = $response->json();

        if (! $response->successful() || ! is_array($answer)) {
            throw new PlugException("Smart Life answered HTTP {$response->status()}.");
        }

        return $answer;
    }

    /** @param  array<string, mixed>  $content */
    private function encrypt(array $content, string $secret): string
    {
        $nonce = Str::random(12);
        $tag = '';
        $encrypted = openssl_encrypt((string) json_encode($content), 'aes-128-gcm', $secret, OPENSSL_RAW_DATA, $nonce, $tag);

        return base64_encode($nonce.$encrypted.$tag);
    }

    private function decrypt(string $content, string $secret): mixed
    {
        $content = (string) base64_decode($content, true);
        $text = openssl_decrypt(substr($content, 12, -16), 'aes-128-gcm', $secret, OPENSSL_RAW_DATA, substr($content, 0, 12), substr($content, -16));

        if ($text === false) {
            throw new PlugException('Unreadable answer from Smart Life.');
        }

        return json_decode($text, true) ?? $text;
    }

    private function account(): ?PlugAccount
    {
        return PlugAccount::query()->firstWhere('provider', self::PROVIDER);
    }
}
