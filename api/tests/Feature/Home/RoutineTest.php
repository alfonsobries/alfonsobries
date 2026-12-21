<?php

declare(strict_types=1);

use App\Models\User;
use App\Notifications\RoutineChangedNotification;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Notification;

beforeEach(function (): void {
    Notification::fake();
    $this->alfonso = User::factory()->create(['family_member' => 'alfonso']);
    $this->saida = User::factory()->create(['family_member' => 'saida']);
    $this->settings = ['weekdays' => [0, 1, 2, 3], 'morning' => 540, 'start' => 770, 'length' => 40, 'warnings' => [20, 10], 'phrases' => ['Una frase'], 'emergency' => 'Un texto'];
});

it('starts empty', function (): void {
    $this->actingAs($this->alfonso)->getJson(route('api.routines.show', 'gimnasio'))
        ->assertOk()->assertJsonPath('data.settings', null)->assertJsonPath('data.days', []);
});

it('keeps the settings encrypted', function (): void {
    $this->actingAs($this->alfonso)->putJson(route('api.routines.update', 'gimnasio'), $this->settings)->assertOk();
    $this->actingAs($this->alfonso)->getJson(route('api.routines.show', 'gimnasio'))->assertJsonPath('data.settings.phrases', ['Una frase']);

    expect(DB::table('routines')->value('settings'))->not->toContain('frase');
});

it('refuses a routine that makes no sense', function (): void {
    $this->actingAs($this->alfonso)->putJson(route('api.routines.update', 'gimnasio'), [...$this->settings, 'weekdays' => [7], 'length' => 2])
        ->assertJsonValidationErrors(['weekdays.0', 'length']);
});

it('keeps the first answer of a day', function (): void {
    $url = route('api.routines.days.update', ['gimnasio', '2026-12-21']);
    $this->actingAs($this->alfonso)->putJson($url, ['is_seen' => true, 'start_minutes' => 800])->assertOk();
    $this->actingAs($this->alfonso)->putJson($url, ['is_seen' => false, 'started_at' => '2026-12-21T19:20:00Z'])
        ->assertJsonPath('data.is_seen', true)->assertJsonPath('data.start_minutes', 800);
    $this->actingAs($this->alfonso)->putJson($url, ['is_seen' => true, 'outcome' => 'exercise', 'finished_at' => '2026-12-21T20:00:00Z'])
        ->assertJsonPath('data.started_at', '2026-12-21T19:20:00+00:00');
    $this->actingAs($this->alfonso)->putJson($url, ['is_seen' => true, 'outcome' => 'cancelled'])->assertJsonPath('data.outcome', 'exercise');

    $this->actingAs($this->alfonso)->getJson(route('api.routines.show', 'gimnasio'))->assertJsonCount(1, 'data.days');
});

it('refuses unknown answers and days', function (): void {
    $this->actingAs($this->alfonso)->putJson(route('api.routines.days.update', ['gimnasio', '2026-12-21']), ['is_seen' => true, 'outcome' => 'nap'])->assertJsonValidationErrors('outcome');
    $this->actingAs($this->alfonso)->putJson('/api/routines/gimnasio/days/hoy', ['is_seen' => true])->assertNotFound();
});

it('belongs to each parent', function (): void {
    $this->actingAs($this->alfonso)->putJson(route('api.routines.update', 'gimnasio'), $this->settings)->assertOk();
    $this->actingAs($this->saida)->getJson(route('api.routines.show', 'gimnasio'))->assertJsonPath('data.settings', null);
    $this->actingAs(User::factory()->create())->getJson(route('api.routines.show', 'gimnasio'))->assertForbidden();
});

it('wakes the phone when a day is moved or answered', function (): void {
    $url = route('api.routines.days.update', ['gimnasio', '2026-12-21']);
    $this->actingAs($this->alfonso)->putJson($url, ['is_seen' => true])->assertOk();
    $this->actingAs($this->alfonso)->putJson($url, ['is_seen' => true])->assertOk();
    Notification::assertSentToTimes($this->alfonso, RoutineChangedNotification::class, 1);

    $this->actingAs($this->alfonso)->putJson($url, ['is_seen' => true, 'outcome' => 'exercise'])->assertOk();
    $this->actingAs($this->alfonso)->putJson($url, ['is_seen' => true, 'outcome' => 'exercise'])->assertOk();
    Notification::assertSentToTimes($this->alfonso, RoutineChangedNotification::class, 2);
    Notification::assertNotSentTo($this->saida, RoutineChangedNotification::class);

    expect((new RoutineChangedNotification)->toApns($this->alfonso)->toPayload())->toBe(['aps' => ['content-available' => 1]]);
});
