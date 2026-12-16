<?php

use App\Models\DeviceToken;
use App\Models\User;
use App\Notifications\ClimateAutomationNotification;
use Illuminate\Http\Client\Request;
use Illuminate\Support\Facades\Http;

beforeEach(function () {
    $key = openssl_pkey_new(['private_key_type' => OPENSSL_KEYTYPE_EC, 'curve_name' => 'prime256v1']);
    openssl_pkey_export($key, $pem);
    config(['services.apns.key_id' => 'ABC1234567', 'services.apns.private_key' => base64_encode($pem)]);

    $this->saida = User::factory()->create(['family_member' => 'saida', 'name' => 'Saida']);
    $this->token = str_repeat('ab', 32);
});

it('registers an iPhone and retires its old token', function () {
    DeviceToken::create(['user_id' => $this->saida->id, 'expo_token' => 'ExponentPushToken[abcdefghijklmnopqrstuv]']);

    $this->actingAs($this->saida)
        ->postJson(route('api.push-tokens.store'), ['apns_token' => $this->token, 'environment' => 'production'])
        ->assertCreated();

    expect(DeviceToken::sole()->apns_token)->toBe($this->token);
});

it('rejects something that is not a device token', function () {
    $this->actingAs($this->saida)
        ->postJson(route('api.push-tokens.store'), ['apns_token' => '../../x', 'environment' => 'production'])
        ->assertUnprocessable();
});

it('sends the push to the environment the app was built for', function () {
    Http::fake(['api.sandbox.push.apple.com/*' => Http::response()]);
    DeviceToken::create(['user_id' => $this->saida->id, 'apns_token' => $this->token, 'apns_environment' => 'development']);

    $this->saida->notify(new ClimateAutomationNotification(switchedOn: false, count: 2));

    Http::assertSent(fn (Request $request): bool => str_ends_with($request->url(), $this->token)
        && $request['aps']['alert']['title'] === 'Aires apagados'
        && $request->hasHeader('apns-topic'));
});

it('forgets a phone that no longer has the app', function () {
    Http::fake(['api.push.apple.com/*' => Http::response(['reason' => 'Unregistered'], 410)]);
    DeviceToken::create(['user_id' => $this->saida->id, 'apns_token' => $this->token, 'apns_environment' => 'production']);

    $this->saida->notify(new ClimateAutomationNotification(switchedOn: false, count: 2));

    expect(DeviceToken::count())->toBe(0);
});
