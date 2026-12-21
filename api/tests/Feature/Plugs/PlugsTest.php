<?php

declare(strict_types=1);

use App\Climate\Presence;
use App\Models\PlugAccount;
use App\Models\PlugRule;
use App\Models\PlugSetting;
use App\Models\User;
use App\Notifications\PlugMissedNotification;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Http;
use Illuminate\Support\Facades\Notification;
use Tests\Fakes\FakeTuya;

const LAMP = 'tuya.lamp1.switch_1';

beforeEach(function (): void {
    Http::preventStrayRequests();
    Notification::fake();
    // A Monday at 17:59 in Mexico City.
    $this->travelTo('2026-12-21T23:59:00Z');
    $this->alfonso = User::factory()->create(['family_member' => 'alfonso', 'name' => 'Alfonso']);
    $this->saida = User::factory()->create(['family_member' => 'saida', 'name' => 'Saida']);
});

function rule(array $values = []): PlugRule
{
    return PlugRule::query()->create(['plug' => LAMP, 'weekdays' => [0], 'on_minute' => 18 * 60, 'off_minute' => 23 * 60, 'is_enabled' => true, 'handled_at' => now(), ...$values]);
}

function everyoneOut(int $minutesAgo = 10): void
{
    User::query()->update(['presence' => Presence::Away, 'presence_changed_at' => now()->subMinutes($minutesAgo)]);
}

it('links the account once the code is scanned', function (): void {
    $tuya = FakeTuya::install(['lamp1' => FakeTuya::plug('Lámpara')], linked: false);
    $this->actingAs($this->alfonso);

    $this->getJson(route('api.plugs.index'))->assertOk()->assertJsonPath('data', ['is_linked' => false, 'plugs' => []]);
    $this->postJson(route('api.plugs.link'), ['user_code' => 'bad'])->assertUnprocessable()->assertJsonPath('message', __('plugs.bad_code'));
    $this->postJson(route('api.plugs.link'), ['user_code' => 'good'])->assertOk()->assertJsonPath('data.qr', 'tuyaSmart--qrLogin?token=scan-me');
    $this->postJson(route('api.plugs.claim', 'scan-me'))->assertOk()->assertJsonPath('data.is_linked', false);

    $tuya->wasScanned = true;
    $this->postJson(route('api.plugs.claim', 'scan-me'))->assertOk()->assertJsonPath('data.is_linked', true);
    $this->getJson(route('api.plugs.index'))->assertOk()->assertJsonPath('data.plugs.0.name', 'Lámpara');
    $this->postJson(route('api.plugs.claim', 'another'))->assertNotFound();

    expect(DB::table('plug_accounts')->value('session'))->not->toContain('refresh-1');

    $this->deleteJson(route('api.plugs.unlink'))->assertOk()->assertJsonPath('data.is_linked', false);
});

it('lists each outlet and nothing that is not a plug', function (): void {
    FakeTuya::install([
        'lamp1' => FakeTuya::plug('Lámpara', on: true, status: ['cur_power' => 123, 'child_lock' => false]),
        'strip1' => ['name' => 'Regleta', 'category' => 'pc', 'online' => true, 'status' => ['switch_1' => true, 'switch_2' => false, 'switch_usb1' => true]],
        'door1' => ['name' => 'Puerta', 'category' => 'ms', 'online' => true, 'status' => ['switch_1' => false, 'unlock_app' => true]],
    ]);

    $plugs = $this->actingAs($this->saida)->getJson(route('api.plugs.index'))->assertOk()->json('data.plugs');

    expect(array_column($plugs, 'name'))->toBe(['Lámpara', 'Regleta 1', 'Regleta 2', 'Regleta USB'])
        ->and($plugs[0])->toMatchArray(['id' => LAMP, 'is_on' => true, 'watts' => 12.3, 'off_when_away' => false, 'timer' => null, 'rules' => []]);
});

it('never sends a command to something that is not a plug', function (string $id): void {
    $tuya = FakeTuya::install([
        'lamp1' => FakeTuya::plug('Lámpara'),
        'door1' => ['name' => 'Puerta', 'category' => 'ms', 'online' => true, 'status' => ['switch_1' => false]],
    ]);

    $this->actingAs($this->alfonso)->patchJson(route('api.plugs.update', $id), ['is_on' => true])->assertNotFound();
    expect($tuya->commands)->toBe([]);
})->with(['tuya.door1.switch_1', 'tuya.lamp1.child_lock', 'tuya.lamp1.countdown_1', 'tuya.lamp1', 'lamp1']);

it('switches a plug and says when it is offline', function (): void {
    $tuya = FakeTuya::install(['lamp1' => FakeTuya::plug('Lámpara'), 'fan1' => FakeTuya::plug('Ventilador', online: false)]);
    $this->actingAs($this->alfonso);

    $this->patchJson(route('api.plugs.update', LAMP), ['is_on' => true])->assertOk()->assertJsonPath('data.is_on', true);
    expect($tuya->commands)->toBe([['device' => 'lamp1', 'code' => 'switch_1', 'value' => true]]);

    // The cloud still repeats the old state for a moment.
    $tuya->devices['lamp1']['status']['switch_1'] = false;
    $this->getJson(route('api.plugs.index'))->assertJsonPath('data.plugs.0.is_on', true);
    $this->travel(1)->minutes();
    $this->getJson(route('api.plugs.index'))->assertJsonPath('data.plugs.0.is_on', false);

    $this->patchJson(route('api.plugs.update', 'tuya.fan1.switch_1'), ['is_on' => true])->assertConflict()->assertJsonPath('message', __('plugs.plug_offline'));
});

it('is only for the parents', function (): void {
    FakeTuya::install([]);
    $this->actingAs(User::factory()->create())->getJson(route('api.plugs.index'))->assertForbidden();
});

it('renews the session before it ends and when it is rejected', function (): void {
    $tuya = FakeTuya::install(['lamp1' => FakeTuya::plug('Lámpara')], expiresIn: 30);
    $this->actingAs($this->alfonso)->getJson(route('api.plugs.index'))->assertOk();
    expect($tuya->renewals)->toBe(1)
        ->and(PlugAccount::query()->sole()->session)->toMatchArray(['access_token' => 'access-2', 'refresh_token' => 'refresh-2']);

    $this->getJson(route('api.plugs.index'))->assertOk();
    expect($tuya->renewals)->toBe(1);
});

it('asks to link again when the account was unlinked elsewhere', function (): void {
    $tuya = FakeTuya::install(['lamp1' => FakeTuya::plug('Lámpara')]);
    $tuya->isRevoked = true;

    $this->actingAs($this->alfonso)->getJson(route('api.plugs.index'))->assertConflict()->assertJsonPath('message', __('plugs.not_linked'));
    $this->getJson(route('api.plugs.index'))->assertOk()->assertJsonPath('data.is_linked', false);
});

it('keeps the hours of a plug', function (): void {
    FakeTuya::install(['lamp1' => FakeTuya::plug('Lámpara')]);
    $this->actingAs($this->alfonso);
    $body = ['weekdays' => [0, 4], 'on_minute' => 1080, 'off_minute' => 60, 'is_enabled' => true];

    $id = $this->postJson(route('api.plugs.rules.store', LAMP), $body)->assertCreated()->json('data.id');
    $this->putJson(route('api.plugs.rules.update', $id), [...$body, 'off_minute' => null, 'is_enabled' => false])->assertOk();
    $this->getJson(route('api.plugs.index'))->assertJsonPath('data.plugs.0.rules', [['id' => $id, 'weekdays' => [0, 4], 'on_minute' => 1080, 'off_minute' => null, 'is_enabled' => false]]);

    $this->postJson(route('api.plugs.rules.store', LAMP), [...$body, 'weekdays' => []])->assertJsonValidationErrors('weekdays');
    $this->postJson(route('api.plugs.rules.store', LAMP), [...$body, 'off_minute' => 1080])->assertJsonValidationErrors('off_minute');
    $this->postJson(route('api.plugs.rules.store', LAMP), [...$body, 'on_minute' => null, 'off_minute' => null])->assertJsonValidationErrors('on_minute');
    $this->postJson(route('api.plugs.rules.store', 'tuya.door1.switch_1'), $body)->assertNotFound();
    $this->deleteJson(route('api.plugs.rules.destroy', $id))->assertNoContent();
    expect(PlugRule::query()->count())->toBe(0);
});

it('switches at each end of a range, once', function (): void {
    $tuya = FakeTuya::install(['lamp1' => FakeTuya::plug('Lámpara')]);
    rule();

    $this->artisan('plugs:run')->assertSuccessful();
    expect($tuya->commands)->toBe([]);

    $this->travelTo('2026-12-22T00:00:10Z');
    $this->artisan('plugs:run');
    // Somebody switches it off by hand: it stays off.
    $tuya->devices['lamp1']['status']['switch_1'] = false;
    $this->travel(5)->minutes();
    $this->artisan('plugs:run');
    expect(array_column($tuya->commands, 'value'))->toBe([true]);

    $this->travelTo('2026-12-22T05:00:10Z');
    $this->artisan('plugs:run');
    expect(array_column($tuya->commands, 'value'))->toBe([true, false]);
});

it('ends the next day when the range crosses midnight', function (): void {
    $tuya = FakeTuya::install(['lamp1' => FakeTuya::plug('Lámpara')]);
    rule(['off_minute' => 6 * 60, 'handled_at' => now()->addMinutes(2)]);

    $this->travelTo('2026-12-22T12:00:10Z');
    $this->artisan('plugs:run');
    expect(array_column($tuya->commands, 'value'))->toBe([false]);
});

it('stays on while another range covers it', function (): void {
    $tuya = FakeTuya::install(['lamp1' => FakeTuya::plug('Lámpara')]);
    rule(['handled_at' => now()->addMinutes(2)]);
    rule(['on_minute' => 22 * 60, 'off_minute' => 60, 'handled_at' => now()->addHours(5)]);

    $this->travelTo('2026-12-22T05:00:10Z');
    $this->artisan('plugs:run');
    expect($tuya->commands)->toBe([]);

    $this->travelTo('2026-12-22T07:00:10Z');
    $this->artisan('plugs:run');
    expect(array_column($tuya->commands, 'value'))->toBe([false]);
});

it('keeps trying an offline plug and then tells the parents once', function (): void {
    $tuya = FakeTuya::install(['lamp1' => FakeTuya::plug('Lámpara', online: false)]);
    rule();

    $this->travelTo('2026-12-22T00:10:00Z');
    $this->artisan('plugs:run');
    Notification::assertNothingSent();

    $this->travelTo('2026-12-22T00:31:00Z');
    $this->artisan('plugs:run');
    $this->artisan('plugs:run');
    Notification::assertSentToTimes($this->saida, PlugMissedNotification::class, 1);

    $tuya->devices['lamp1']['online'] = true;
    $this->artisan('plugs:run');
    expect($tuya->commands)->toBe([]);
});

it('switches a late plug as soon as it answers', function (): void {
    $tuya = FakeTuya::install(['lamp1' => FakeTuya::plug('Lámpara', online: false)]);
    rule();
    $this->travelTo('2026-12-22T00:05:00Z');
    $this->artisan('plugs:run');
    $tuya->devices['lamp1']['online'] = true;
    $this->artisan('plugs:run');
    expect(array_column($tuya->commands, 'value'))->toBe([true]);
});

it('ends a timer once', function (): void {
    $tuya = FakeTuya::install(['lamp1' => FakeTuya::plug('Lámpara', on: true)]);
    $this->actingAs($this->alfonso)->patchJson(route('api.plugs.update', LAMP), ['timer' => ['minutes' => 30, 'on' => false]])->assertOk()->assertJsonPath('data.timer.on', false);

    $this->artisan('plugs:run');
    expect($tuya->commands)->toBe([]);
    $this->travel(30)->minutes();
    $this->artisan('plugs:run');
    $this->artisan('plugs:run');
    expect(array_column($tuya->commands, 'value'))->toBe([false])->and(PlugSetting::query()->sole()->timer_at)->toBeNull();

    $this->patchJson(route('api.plugs.update', LAMP), ['timer' => ['minutes' => 30, 'on' => true]])->assertOk();
    $this->patchJson(route('api.plugs.update', LAMP), ['timer' => null])->assertOk()->assertJsonPath('data.timer', null);
});

it('switches off what was on when everyone leaves, and back on when somebody returns', function (): void {
    $tuya = FakeTuya::install(['lamp1' => FakeTuya::plug('Lámpara', on: true), 'fan1' => FakeTuya::plug('Ventilador')]);
    $this->actingAs($this->alfonso);

    foreach ([LAMP, 'tuya.fan1.switch_1'] as $plug) {
        $this->patchJson(route('api.plugs.update', $plug), ['off_when_away' => true])->assertOk();
    }

    everyoneOut(minutesAgo: 2);
    $this->artisan('plugs:run');
    expect($tuya->commands)->toBe([]);

    $this->travel(5)->minutes();
    $this->artisan('plugs:run');
    $this->artisan('plugs:run');
    expect($tuya->commands)->toBe([['device' => 'lamp1', 'code' => 'switch_1', 'value' => false]]);

    $this->saida->forceFill(['presence' => Presence::Home, 'presence_changed_at' => now()])->save();
    $this->artisan('plugs:run');
    $this->artisan('plugs:run');
    expect($tuya->commands)->toHaveCount(2)->and($tuya->commands[1])->toMatchArray(['device' => 'lamp1', 'value' => true]);
});

it('switches off when the chosen parent leaves, whoever stays home', function (): void {
    $tuya = FakeTuya::install(['lamp1' => FakeTuya::plug('Lámpara', on: true)]);
    $this->actingAs($this->alfonso);
    $this->patchJson(route('api.plugs.update', LAMP), ['off_when_away' => true, 'away_member' => 'somebody'])->assertUnprocessable();
    $this->patchJson(route('api.plugs.update', LAMP), ['off_when_away' => true, 'away_member' => 'alfonso'])->assertOk()->assertJsonPath('data.away_member', 'alfonso');

    $this->saida->forceFill(['presence' => Presence::Away, 'presence_changed_at' => now()->subHour()])->save();
    $this->artisan('plugs:run');
    expect($tuya->commands)->toBe([]);

    $this->saida->forceFill(['presence' => Presence::Home])->save();
    $this->alfonso->forceFill(['presence' => Presence::Away, 'presence_changed_at' => now()])->save();
    $this->artisan('plugs:run');
    expect($tuya->commands)->toBe([]);

    $this->travel(6)->minutes();
    $this->artisan('plugs:run');
    $this->artisan('plugs:run');
    expect(array_column($tuya->commands, 'value'))->toBe([false]);

    $this->alfonso->forceFill(['presence' => Presence::Home, 'presence_changed_at' => now()])->save();
    $this->artisan('plugs:run');
    $this->artisan('plugs:run');
    expect(array_column($tuya->commands, 'value'))->toBe([false, true]);
});

it('keeps its hours for the return of who it follows', function (): void {
    $tuya = FakeTuya::install(['lamp1' => FakeTuya::plug('Lámpara')]);
    PlugSetting::query()->create(['plug' => LAMP, 'off_when_away' => true, 'away_member' => 'alfonso']);
    rule(['off_minute' => 20 * 60]);
    $moves = function (Presence $presence): void {
        $this->alfonso->forceFill(['presence' => $presence, 'presence_changed_at' => now()->subMinutes(10)])->save();
        $this->artisan('plugs:run');
    };

    // Out at 18:00, when it had to come on; back at 19:00.
    $moves(Presence::Away);
    $this->travel(2)->minutes();
    $this->artisan('plugs:run');
    expect($tuya->commands)->toBe([]);
    $this->travel(1)->hours();
    $moves(Presence::Home);
    expect(array_column($tuya->commands, 'value'))->toBe([true]);

    // Out again at 19:30 and back at 21:00, when its hours are over.
    $this->travel(30)->minutes();
    $moves(Presence::Away);
    $this->travel(30)->minutes();
    $this->artisan('plugs:run');
    $this->travel(1)->hours();
    $moves(Presence::Home);
    expect(array_filter(array_column($tuya->commands, 'value')))->toHaveCount(1)
        ->and(PlugSetting::query()->sole()->away_state)->toBeNull();
});
