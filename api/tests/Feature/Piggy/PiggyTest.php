<?php

declare(strict_types=1);

use App\Events\PiggyChanged;
use App\Models\PiggyEntry;
use App\Models\PiggyWish;
use App\Models\User;
use Illuminate\Http\UploadedFile;
use Illuminate\Support\Facades\Event;
use Illuminate\Support\Facades\Storage;
use Illuminate\Support\Str;

beforeEach(function (): void {
    Event::fake([PiggyChanged::class]);
    Storage::fake('s3');
    $this->travelTo('2027-03-15T18:00:00Z');
    $this->alfonso = User::factory()->create(['family_member' => 'alfonso']);
    $this->saida = User::factory()->create(['family_member' => 'saida']);
    $this->actingAs($this->alfonso);
});

/** @param array<string, mixed> $changes */
function piggyMovement(int $amount, array $changes = []): array
{
    return ['key' => (string) Str::uuid7(), 'amount' => $amount, 'emoji' => '👵', 'note' => null, 'happened_on' => '2027-03-15', ...$changes];
}

function piggyWish(string $child = 'regina', int $price = 200, bool $main = false): PiggyWish
{
    return PiggyWish::query()->create(['child' => $child, 'name' => 'Muñeca', 'emoji' => '🪆', 'price' => $price, 'is_main' => $main]);
}

it('shows both parents the same banks, one per child', function (): void {
    $this->postJson(route('api.piggy.entries.store', 'regina'), piggyMovement(150))->assertCreated()->assertJsonPath('data.banks.0.balance', 150);

    $this->actingAs($this->saida)->getJson(route('api.piggy.show'))->assertOk()
        ->assertJsonPath('data.banks.0.child', 'regina')->assertJsonPath('data.banks.0.entries.0.emoji', '👵')
        ->assertJsonPath('data.banks.1.child', 'andres')->assertJsonPath('data.banks.1.balance', 0)->assertJsonPath('data.banks.1.entries', []);
    Event::assertDispatchedTimes(PiggyChanged::class, 1);
});

it('keeps everyone else out', function (): void {
    $this->actingAs(User::factory()->create(['family_member' => null]))->getJson(route('api.piggy.show'))->assertForbidden();
});

it('counts a movement sent twice once', function (): void {
    $movement = piggyMovement(50);
    $this->postJson(route('api.piggy.entries.store', 'andres'), $movement)->assertCreated();
    $this->postJson(route('api.piggy.entries.store', 'andres'), $movement)->assertCreated()->assertJsonPath('data.banks.1.balance', 50);
});

it('never lets a bank owe money', function (): void {
    $this->postJson(route('api.piggy.entries.store', 'regina'), piggyMovement(100));
    $this->postJson(route('api.piggy.entries.store', 'andres'), piggyMovement(500));
    $deposit = PiggyEntry::query()->where('child', 'regina')->firstOrFail();

    $this->postJson(route('api.piggy.entries.store', 'regina'), piggyMovement(-101))->assertJsonValidationErrors(['amount' => __('piggy.not_enough', ['child' => 'Regina'])]);
    $this->postJson(route('api.piggy.entries.store', 'regina'), piggyMovement(-60))->assertCreated()->assertJsonPath('data.banks.0.balance', 40);
    $this->putJson(route('api.piggy.entries.update', $deposit), piggyMovement(50))->assertUnprocessable();
    $this->deleteJson(route('api.piggy.entries.destroy', $deposit))->assertUnprocessable();
    expect($deposit->refresh()->amount)->toBe(100);
});

it('refuses cents, nothing, days to come and other children', function (): void {
    foreach ([['amount' => 10.5], ['amount' => 0], ['happened_on' => '2027-03-16'], ['key' => 'x']] as $wrong) {
        $this->postJson(route('api.piggy.entries.store', 'regina'), piggyMovement(10, $wrong))->assertUnprocessable();
    }
    $this->postJson(route('api.piggy.entries.store', 'pedro'), piggyMovement(10))->assertNotFound();
});

it('keeps one main wish per child', function (): void {
    $first = piggyWish(main: true);
    $other = piggyWish('andres', main: true);

    $this->postJson(route('api.piggy.wishes.store', 'regina'), ['name' => 'Bici', 'emoji' => '🚲', 'price' => 900, 'is_main' => true])->assertCreated()
        ->assertJsonPath('data.banks.0.wishes.0.name', 'Bici')->assertJsonPath('data.saved_wish_id', PiggyWish::query()->latest('id')->value('id'));

    expect($first->refresh()->is_main)->toBeFalse()->and($other->refresh()->is_main)->toBeTrue();
});

it('buys a wish once and only with enough money', function (): void {
    $wish = piggyWish(price: 200);
    $this->postJson(route('api.piggy.entries.store', 'regina'), piggyMovement(150));
    $this->postJson(route('api.piggy.wishes.buy', $wish), ['key' => (string) Str::uuid7()])->assertUnprocessable();
    $this->postJson(route('api.piggy.entries.store', 'regina'), piggyMovement(80));

    $this->postJson(route('api.piggy.wishes.buy', $wish), ['key' => (string) Str::uuid7()])->assertOk()
        ->assertJsonPath('data.banks.0.balance', 30)->assertJsonPath('data.banks.0.wishes.0.bought_on', '2027-03-15');
    $this->postJson(route('api.piggy.wishes.buy', $wish), ['key' => (string) Str::uuid7()])->assertOk()->assertJsonPath('data.banks.0.balance', 30);

    $purchase = PiggyEntry::query()->where('piggy_wish_id', $wish->id)->firstOrFail();
    $this->putJson(route('api.piggy.entries.update', $purchase), piggyMovement(20))->assertJsonValidationErrors('amount');
    // Taking the purchase back makes it a wish again.
    $this->deleteJson(route('api.piggy.entries.destroy', $purchase))->assertOk()->assertJsonPath('data.banks.0.balance', 230)->assertJsonPath('data.banks.0.wishes.0.bought_on', null);
});

it('keeps the money that bought a wish out after deleting it', function (): void {
    $wish = piggyWish(price: 20);
    $this->postJson(route('api.piggy.entries.store', 'regina'), piggyMovement(50));
    $this->postJson(route('api.piggy.wishes.buy', $wish), ['key' => (string) Str::uuid7()]);

    $this->deleteJson(route('api.piggy.wishes.destroy', $wish))->assertOk()->assertJsonPath('data.banks.0.balance', 30)->assertJsonPath('data.banks.0.wishes', []);
});

it('stores one picture per wish', function (): void {
    $wish = piggyWish();
    $this->getJson(route('api.piggy.wishes.picture.show', $wish))->assertNotFound();
    $this->postJson(route('api.piggy.wishes.picture.store', $wish), ['file' => UploadedFile::fake()->create('a.pdf', 5, 'application/pdf')])->assertUnprocessable();

    $this->postJson(route('api.piggy.wishes.picture.store', $wish), ['file' => UploadedFile::fake()->image('a.png')])->assertCreated();
    $first = $wish->refresh()->picture;
    $this->postJson(route('api.piggy.wishes.picture.store', $wish), ['file' => UploadedFile::fake()->image('b.png')])->assertCreated();

    Storage::disk('s3')->assertMissing($first)->assertExists($wish->refresh()->picture);
    $this->get(route('api.piggy.wishes.picture.show', $wish))->assertOk()->assertHeader('Content-Type', 'image/png');
    $this->deleteJson(route('api.piggy.wishes.destroy', $wish))->assertOk();
    expect(Storage::disk('s3')->allFiles('piggy'))->toBe([]);
});
