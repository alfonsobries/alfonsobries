<?php

use App\Models\LocationPoint;
use App\Models\User;
use Carbon\CarbonImmutable;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Str;

beforeEach(function () {
    $this->alfonso = User::factory()->create(['family_member' => 'alfonso']);
    $this->saida = User::factory()->create(['family_member' => 'saida']);
});

/**
 * @return array<string, mixed>
 */
function locationPoint(array $overrides = []): array
{
    return array_merge([
        'id' => (string) Str::uuid(),
        'kind' => 'visit',
        'recorded_at' => '2026-12-19T10:00:00-06:00',
        'ended_at' => '2026-12-19T11:30:00-06:00',
        'latitude' => 20.6736,
        'longitude' => -103.344,
        'accuracy' => 25,
    ], $overrides);
}

it('saves points with the coordinates encrypted at rest', function () {
    $this->actingAs($this->alfonso)
        ->postJson(route('api.location-points.store'), ['points' => [locationPoint()]])
        ->assertCreated()
        ->assertJsonPath('data.saved', 1);

    $stored = DB::table('location_points')->first();

    expect($stored->position)->not->toContain('20.6736')
        ->and(LocationPoint::first()->position['latitude'])->toBe(20.6736);
});

it('updates a point sent twice instead of duplicating it', function () {
    $point = locationPoint(['ended_at' => null]);

    $this->actingAs($this->alfonso)->postJson(route('api.location-points.store'), ['points' => [$point]])->assertCreated();
    $this->actingAs($this->alfonso)->postJson(route('api.location-points.store'), ['points' => [[...$point, 'ended_at' => '2026-12-19T12:00:00-06:00']]])->assertCreated();

    expect(LocationPoint::count())->toBe(1)
        ->and(LocationPoint::first()->ended_at?->getTimestamp())->toBe(CarbonImmutable::parse('2026-12-19T18:00:00Z')->getTimestamp());
});

it('rejects coordinates that cannot exist', function () {
    $this->actingAs($this->alfonso)
        ->postJson(route('api.location-points.store'), ['points' => [locationPoint(['latitude' => 120])]])
        ->assertJsonValidationErrors('points.0.latitude');
});

it('deletes only the signed-in person\'s history', function () {
    LocationPoint::factory()->for($this->alfonso)->count(2)->create();
    LocationPoint::factory()->for($this->saida)->create();

    $this->actingAs($this->alfonso)
        ->deleteJson(route('api.location-points.destroy'))
        ->assertOk()
        ->assertJsonPath('data.deleted', 2);

    expect(LocationPoint::count())->toBe(1);
});

it('has no way to read the history back', function () {
    LocationPoint::factory()->for($this->alfonso)->create();

    $this->actingAs($this->alfonso)->getJson('/api/location-points')->assertMethodNotAllowed();
});

it('requires being signed in', function () {
    $this->postJson(route('api.location-points.store'), ['points' => [locationPoint()]])->assertUnauthorized();
});
