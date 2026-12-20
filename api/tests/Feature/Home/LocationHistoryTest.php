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

it('only ever returns the signed-in person\'s own history', function () {
    LocationPoint::factory()->for($this->saida)->create(['recorded_at' => '2026-12-19 15:00:00']);
    $mine = LocationPoint::factory()->for($this->alfonso)->create(['recorded_at' => '2026-12-19 16:00:00']);

    $this->actingAs($this->alfonso)
        ->getJson(route('api.location-points.index', ['from' => '2026-12-19T00:00:00Z', 'to' => '2026-12-20T00:00:00Z']))
        ->assertOk()
        ->assertJsonCount(1, 'data')
        ->assertJsonPath('data.0.id', $mine->client_id);
});

it('includes a visit that began before the range and was still going', function () {
    LocationPoint::factory()->for($this->alfonso)->visit()->create([
        'recorded_at' => '2026-12-18 22:00:00',
        'ended_at' => '2026-12-19 08:00:00',
    ]);
    LocationPoint::factory()->for($this->alfonso)->create(['recorded_at' => '2026-12-17 12:00:00']);

    $this->actingAs($this->alfonso)
        ->getJson(route('api.location-points.index', ['from' => '2026-12-19T00:00:00Z', 'to' => '2026-12-20T00:00:00Z']))
        ->assertOk()
        ->assertJsonCount(1, 'data')
        ->assertJsonPath('data.0.kind', 'visit');
});

it('refuses ranges longer than a month', function () {
    $this->actingAs($this->alfonso)
        ->getJson(route('api.location-points.index', ['from' => '2026-10-01', 'to' => '2026-12-01']))
        ->assertUnprocessable();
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

it('requires being signed in', function () {
    $this->getJson(route('api.location-points.index', ['from' => '2026-12-19', 'to' => '2026-12-20']))->assertUnauthorized();
});
