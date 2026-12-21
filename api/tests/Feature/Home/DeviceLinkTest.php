<?php

declare(strict_types=1);

use App\Models\User;
use Laravel\Sanctum\PersonalAccessToken;

beforeEach(function (): void {
    $this->alfonso = User::factory()->create(['family_member' => 'alfonso']);
});

/** @return array{code: string, secret: string} */
function openLink(): array
{
    return test()->postJson(route('api.auth.devices.store'), ['name' => 'Mac de prueba'])->assertCreated()->json('data');
}

it('signs the device in once a parent approves it', function (): void {
    $link = openLink();

    $this->postJson(route('api.auth.devices.claim', $link['code']), ['secret' => $link['secret']])->assertStatus(202)->assertJsonPath('data.approved', false);

    $this->actingAs($this->alfonso)->getJson(route('api.auth.devices.show', $link['code']))->assertOk()->assertJsonPath('data.name', 'Mac de prueba');
    $this->actingAs($this->alfonso)->postJson(route('api.auth.devices.approve', $link['code']))->assertOk();

    $token = $this->postJson(route('api.auth.devices.claim', $link['code']), ['secret' => $link['secret']])
        ->assertOk()->assertJsonPath('user.id', $this->alfonso->id)->json('token');

    expect(PersonalAccessToken::findToken($token)?->tokenable->is($this->alfonso))->toBeTrue();
});

it('gives the session only once', function (): void {
    $link = openLink();
    $this->actingAs($this->alfonso)->postJson(route('api.auth.devices.approve', $link['code']))->assertOk();
    $this->postJson(route('api.auth.devices.claim', $link['code']), ['secret' => $link['secret']])->assertOk();
    $this->postJson(route('api.auth.devices.claim', $link['code']), ['secret' => $link['secret']])->assertNotFound();
});

it('refuses who only saw the code', function (): void {
    $link = openLink();
    $this->actingAs($this->alfonso)->postJson(route('api.auth.devices.approve', $link['code']))->assertOk();
    $this->postJson(route('api.auth.devices.claim', $link['code']), ['secret' => 'other'])->assertNotFound();
    expect(PersonalAccessToken::count())->toBe(0);
});

it('expires', function (): void {
    $link = openLink();
    $this->travel(11)->minutes();
    $this->actingAs($this->alfonso)->postJson(route('api.auth.devices.approve', $link['code']))->assertNotFound();
});

it('lets only parents approve', function (): void {
    $link = openLink();
    $this->postJson(route('api.auth.devices.approve', $link['code']))->assertUnauthorized();
    $this->actingAs(User::factory()->create())->postJson(route('api.auth.devices.approve', $link['code']))->assertForbidden();
});

it('cannot be approved twice', function (): void {
    $link = openLink();
    $saida = User::factory()->create(['family_member' => 'saida']);
    $this->actingAs($this->alfonso)->postJson(route('api.auth.devices.approve', $link['code']))->assertOk();
    $this->actingAs($saida)->postJson(route('api.auth.devices.approve', $link['code']))->assertNotFound();
});
