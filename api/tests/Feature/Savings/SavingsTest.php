<?php

declare(strict_types=1);

use App\Events\SavingsChanged;
use App\Models\SavingsDocument;
use App\Models\SavingsGoal;
use App\Models\User;
use App\Notifications\SavingsReminderNotification;
use App\Savings\SavingsPlan;
use Illuminate\Support\Facades\Event;
use Illuminate\Support\Facades\Notification;
use Illuminate\Support\Facades\Storage;

beforeEach(function (): void {
    Notification::fake();
    Event::fake([SavingsChanged::class]);
    Storage::fake('s3');
    $this->travelTo('2027-03-15T18:00:00Z');
    $this->alfonso = User::factory()->create(['family_member' => 'alfonso', 'name' => 'Alfonso']);
    $this->saida = User::factory()->create(['family_member' => 'saida', 'name' => 'Saida']);
});

/** Ten instalments, January to October, for the 100,000 left of a 120,000 price. */
function savingsGoal(): SavingsGoal
{
    $goal = SavingsGoal::query()->create(['name' => 'Coche', 'total' => 120_000, 'starts_on' => '2027-01-01', 'due_on' => '2027-10-20']);
    $goal->payments()->create(['name' => 'Enganche', 'amount' => 20_000, 'method' => 'Efectivo', 'paid_on' => '2026-12-01']);
    $goal->accounts()->create(['name' => 'Alfonso', 'owner' => 'alfonso']);
    $goal->accounts()->create(['name' => 'Saida', 'owner' => 'saida']);

    return $goal;
}

function put(SavingsGoal $goal, string $owner, float $amount, string $day, ?User $by = null): void
{
    $goal->accounts()->where('owner', $owner)->firstOrFail()->entries()->create(['user_id' => $by?->id, 'amount' => $amount, 'happened_on' => $day]);
}

it('starts empty and gives each parent an account with the goal', function (): void {
    $this->actingAs($this->alfonso)->getJson(route('api.savings.show'))->assertOk()->assertJsonPath('data.goal', null);

    $body = ['name' => 'Coche', 'total' => 100_000, 'starts_on' => '2027-03-01', 'due_on' => '2027-12-20'];
    $this->putJson(route('api.savings.goal.update'), $body)->assertOk()
        ->assertJsonPath('data.plan.monthly', 10_000)
        ->assertJsonPath('data.accounts.*.owner', ['alfonso', 'saida']);
    $this->putJson(route('api.savings.goal.update'), [...$body, 'total' => 200_000])->assertOk()
        ->assertJsonPath('data.plan.monthly', 20_000)->assertJsonCount(2, 'data.accounts');
    $this->putJson(route('api.savings.goal.update'), [...$body, 'due_on' => '2027-01-01'])->assertUnprocessable();

    expect(SavingsGoal::query()->count())->toBe(1);
    Event::assertDispatchedTimes(SavingsChanged::class, 2);
});

it('adds up what both saved and says what each month needs', function (): void {
    $goal = savingsGoal();
    put($goal, 'alfonso', 10_000, '2027-01-10');
    put($goal, 'saida', 8_000, '2027-02-10');
    put($goal, 'alfonso', -2_000, '2027-02-20');
    put($goal, 'saida', 4_000, '2027-03-02');

    $this->actingAs($this->saida)->getJson(route('api.savings.show'))->assertOk()
        ->assertJsonPath('data.plan', [
            'paid' => 20_000, 'target' => 100_000, 'saved' => 20_000, 'remaining' => 80_000, 'saved_this_month' => 4_000,
            // 84,000 were missing when March began, for eight months.
            'months_left' => 8, 'monthly' => 10_500, 'expected' => 20_000, 'pace' => 8_000,
            // 16,000 before March, and 8,000 in each of the eight months.
            'projected' => 80_000, 'has_started' => true,
        ])
        ->assertJsonPath('data.accounts.*.balance', [8_000, 12_000]);
});

it('spreads the goal over every month before saving starts', function (): void {
    $this->travelTo('2026-12-23T18:00:00Z');
    $goal = savingsGoal();
    put($goal, 'alfonso', 40_000, '2026-12-20');

    $plan = new SavingsPlan($goal, SavingsPlan::today());

    expect($plan->hasStarted)->toBeFalse()->and($plan->monthsLeft)->toBe(10)->and($plan->monthly)->toBe(6_000.0)
        ->and($plan->expected)->toBe(0.0)->and($plan->pace)->toBeNull()->and($plan->projected)->toBeNull();
});

it('asks for everything missing once the date has passed', function (): void {
    $this->travelTo('2027-10-21T18:00:00Z');
    $goal = savingsGoal();
    put($goal, 'alfonso', 60_000, '2027-05-01');

    $plan = new SavingsPlan($goal, SavingsPlan::today());

    expect($plan->monthsLeft)->toBe(0)->and($plan->monthly)->toBe(40_000.0)->and($plan->projected)->toBeNull();
});

it('records, corrects and deletes money', function (): void {
    $account = savingsGoal()->accounts()->firstOrFail();
    $this->actingAs($this->alfonso);
    $body = ['account_id' => $account->id, 'amount' => 40_000, 'note' => null, 'happened_on' => '2027-03-15'];

    $entry = $this->postJson(route('api.savings.entries.store'), $body)->assertCreated()->assertJsonPath('data.plan.saved', 40_000)->json('data.entries.0.id');
    $this->postJson(route('api.savings.entries.store'), [...$body, 'amount' => -40_001])->assertUnprocessable()->assertJsonPath('message', __('savings.not_enough', ['account' => 'Alfonso']));
    $this->postJson(route('api.savings.entries.store'), [...$body, 'amount' => -1_000])->assertCreated()->assertJsonPath('data.plan.saved', 39_000);
    $this->postJson(route('api.savings.entries.store'), [...$body, 'happened_on' => '2027-03-16'])->assertUnprocessable();
    $this->postJson(route('api.savings.entries.store'), [...$body, 'amount' => 0])->assertUnprocessable();
    $this->putJson(route('api.savings.entries.update', $entry), [...$body, 'amount' => 30_000])->assertOk()->assertJsonPath('data.plan.saved', 29_000);
    $this->deleteJson(route('api.savings.accounts.destroy', $account))->assertConflict();
    $this->deleteJson(route('api.savings.entries.destroy', $entry))->assertOk()->assertJsonPath('data.plan.saved', -1_000);
});

it('manages accounts', function (): void {
    savingsGoal();
    $this->actingAs($this->saida);

    $id = $this->postJson(route('api.savings.accounts.store'), ['name' => 'Cetes', 'owner' => null])->assertCreated()->json('data.accounts.2.id');
    $this->putJson(route('api.savings.accounts.update', $id), ['name' => 'Inversión', 'owner' => 'saida'])->assertOk()->assertJsonPath('data.accounts.2.name', 'Inversión');
    $this->deleteJson(route('api.savings.accounts.destroy', $id))->assertOk()->assertJsonCount(2, 'data.accounts');
});

it('keeps receipts encrypted and gives them only to the parents', function (): void {
    $goal = savingsGoal();
    $document = SavingsDocument::keep($goal, $goal->payments()->firstOrFail(), 'Recibo', 'application/pdf', '%PDF secret');

    expect(Storage::disk('s3')->get($document->path))->not->toContain('secret');

    $this->getJson(route('api.savings.documents.show', $document))->assertUnauthorized();
    $this->actingAs(User::factory()->create())->getJson(route('api.savings.documents.show', $document))->assertForbidden();
    $this->actingAs($this->saida)->get(route('api.savings.documents.show', $document))->assertOk()->assertHeader('Content-Type', 'application/pdf')->assertContent('%PDF secret');
    $this->getJson(route('api.savings.show'))->assertJsonPath('data.payments.0.documents.0.name', 'Recibo')->assertJsonPath('data.documents', []);
});

it('reminds on the last day only whoever recorded nothing', function (): void {
    $goal = savingsGoal();
    put($goal, 'alfonso', 5_000, '2027-03-02', $this->alfonso);

    $this->artisan('savings:remind')->assertSuccessful();
    Notification::assertNothingSent();

    // Still the 31st in Mexico City.
    $this->travelTo('2027-04-01T03:00:00Z');
    $this->artisan('savings:remind')->assertSuccessful();

    Notification::assertNotSentTo($this->alfonso, SavingsReminderNotification::class);
    Notification::assertSentTo($this->saida, SavingsReminderNotification::class, function (SavingsReminderNotification $notification): bool {
        $message = $notification->toApns($this->saida);

        return str_contains((string) $message->body, '$5,000 de $12,500') && str_contains((string) $message->body, '$95,000 para el 20 de octubre de 2027') && $message->url === 'alfonsobries://ahorro';
    });
});

it('stays quiet before the start and once there is enough', function (string $now, float $saved): void {
    $this->travelTo($now);
    put(savingsGoal(), 'alfonso', $saved, '2026-12-20');

    $this->artisan('savings:remind')->assertSuccessful();

    Notification::assertNothingSent();
})->with([['2026-12-31T18:00:00Z', 1], ['2027-03-31T18:00:00Z', 100_000]]);
