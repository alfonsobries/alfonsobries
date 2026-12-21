<?php

declare(strict_types=1);

namespace Tests\Fakes;

use App\Models\PlugAccount;
use Illuminate\Http\Client\Request;
use Illuminate\Support\Facades\Http;

/**
 * A stand-in for Smart Life's cloud that speaks the real protocol: it checks
 * the signature, decrypts what it is sent and encrypts what it answers.
 */
class FakeTuya
{
    public string $accessToken = 'access-1';

    public string $refreshToken = 'refresh-1';

    public bool $wasScanned = false;

    public bool $isRevoked = false;

    public int $renewals = 0;

    /** @var list<array{device: string, code: string, value: mixed}> */
    public array $commands = [];

    /** @param  array<string, array{name: string, category: string, online: bool, status: array<string, mixed>}>  $devices */
    public function __construct(public array $devices) {}

    /** @param  array<string, array{name: string, category: string, online: bool, status: array<string, mixed>}>  $devices */
    public static function install(array $devices, bool $linked = true, int $expiresIn = 7200): self
    {
        $fake = new self($devices);
        Http::fake([
            'apigw.iotbing.com/*' => fn (Request $request) => $fake->login($request),
            'apigw.tuyaus.com/*' => fn (Request $request) => $fake->handle($request),
        ]);

        if ($linked) {
            PlugAccount::query()->create(['provider' => 'tuya', 'session' => [
                'user_code' => 'abc', 'endpoint' => 'https://apigw.tuyaus.com', 'uid' => 'u1',
                'access_token' => 'access-1', 'refresh_token' => 'refresh-1', 'expires_at' => now()->addSeconds($expiresIn)->getTimestamp(),
            ]]);
        }

        return $fake;
    }

    /** @return array{name: string, category: string, online: bool, status: array<string, mixed>} */
    public static function plug(string $name, bool $on = false, bool $online = true, array $status = []): array
    {
        return ['name' => $name, 'category' => 'cz', 'online' => $online, 'status' => ['switch_1' => $on, 'countdown_1' => 0, ...$status]];
    }

    private function login(Request $request): mixed
    {
        if ($request->method() === 'POST') {
            return str_contains($request->url(), 'usercode=good')
                ? Http::response(['success' => true, 'result' => ['qrcode' => 'scan-me']])
                : Http::response(['success' => false, 'code' => 'E1', 'msg' => 'wrong user code']);
        }

        return $this->wasScanned
            ? Http::response(['success' => true, 't' => now()->getTimestampMs(), 'result' => [
                'access_token' => $this->accessToken, 'refresh_token' => $this->refreshToken, 'expire_time' => 7200, 'uid' => 'u1', 'endpoint' => 'https://apigw.tuyaus.com',
            ]])
            : Http::response(['success' => false, 'code' => 'E2', 'msg' => 'not scanned']);
    }

    private function handle(Request $request): mixed
    {
        $id = $request->header('X-requestId')[0];
        $hashKey = md5($id.$this->refreshToken);
        $secret = substr(hash_hmac('sha256', $hashKey, $id), 0, 16);
        parse_str((string) parse_url($request->url(), PHP_URL_QUERY), $query);
        $body = (string) ($request->data()['encdata'] ?? '');
        $sentQuery = (string) ($query['encdata'] ?? '');
        $body = $request->method() === 'POST' ? $body : '';
        $text = implode('||', array_map(fn (string $name): string => $name.'='.$request->header($name)[0], ['X-appKey', 'X-requestId', 'X-time', 'X-token'])).$sentQuery.$body;

        if ($this->isRevoked || $request->header('X-token')[0] !== $this->accessToken || $request->header('X-sign')[0] !== hash_hmac('sha256', $text, $hashKey)) {
            return Http::response(['success' => false, 'code' => '1004', 'msg' => 'sign invalid']);
        }

        $path = (string) parse_url($request->url(), PHP_URL_PATH);
        $result = match (true) {
            str_contains($path, '/v1.0/m/token/') => $this->renew(),
            str_ends_with($path, '/users/homes') => [['ownerId' => 77, 'name' => 'Casa']],
            str_ends_with($path, '/home/devices') => $this->decrypt($sentQuery, $secret) === ['homeId' => '77'] ? $this->devices() : [],
            str_ends_with($path, '/specifications') => ['functions' => [], 'status' => [['code' => 'cur_power', 'type' => 'Integer', 'values' => '{"unit":"W","scale":1}']]],
            str_ends_with($path, '/commands') => $this->command(explode('/', $path)[4], $this->decrypt($body, $secret)),
        };

        return Http::response(['success' => true, 't' => now()->getTimestampMs(), 'result' => $this->encrypt($result, $secret)]);
    }

    /** @return array<string, mixed> */
    private function renew(): array
    {
        $this->renewals++;
        $this->accessToken = 'access-'.($this->renewals + 1);
        $this->refreshToken = 'refresh-'.($this->renewals + 1);

        return ['accessToken' => $this->accessToken, 'refreshToken' => $this->refreshToken, 'expireTime' => 7200, 'uid' => 'u1'];
    }

    /** @return list<array<string, mixed>> */
    private function devices(): array
    {
        return array_map(fn (string $id, array $device): array => [
            ...$device, 'id' => $id, 'local_key' => 'secret',
            'status' => array_map(fn (string $code, mixed $value): array => compact('code', 'value'), array_keys($device['status']), $device['status']),
        ], array_keys($this->devices), $this->devices);
    }

    /** @param  array{commands: list<array{code: string, value: mixed}>}  $body */
    private function command(string $device, array $body): bool
    {
        foreach ($body['commands'] as $command) {
            $this->commands[] = ['device' => $device, ...$command];
            $this->devices[$device]['status'][$command['code']] = $command['value'];
        }

        return true;
    }

    private function decrypt(string $text, string $secret): mixed
    {
        $raw = base64_decode($text, true);

        return json_decode((string) openssl_decrypt(substr($raw, 12, -16), 'aes-128-gcm', $secret, OPENSSL_RAW_DATA, substr($raw, 0, 12), substr($raw, -16)), true);
    }

    private function encrypt(mixed $value, string $secret): string
    {
        $tag = '';
        $text = openssl_encrypt((string) json_encode($value), 'aes-128-gcm', $secret, OPENSSL_RAW_DATA, 'abcdefghijkl', $tag);

        return base64_encode('abcdefghijkl'.$text.$tag);
    }
}
