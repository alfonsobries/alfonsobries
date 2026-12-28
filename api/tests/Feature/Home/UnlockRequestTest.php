<?php

use App\Models\UnlockRequest;
use App\Models\User;
use App\Notifications\UnlockAnsweredNotification;
use App\Notifications\UnlockRequestedNotification;
use Illuminate\Support\Facades\Notification;

beforeEach(function () {
    Notification::fake();
    $this->alfonso = User::factory()->create(['family_member' => 'alfonso', 'name' => 'Alfonso Bribiesca']);
    $this->saida = User::factory()->create(['family_member' => 'saida', 'name' => 'Saida Pérez']);
});

it('asks the other parent and notifies them', function () {
    $this->actingAs($this->alfonso)
        ->postJson(route('api.unlock-requests.store'), ['group' => 'Redes', 'app' => 'Instagram'])
        ->assertCreated()
        ->assertJsonPath('data.status', 'pending')
        ->assertJsonPath('data.app', 'Instagram')
        ->assertJsonPath('data.requester', 'Alfonso');

    $unlock = UnlockRequest::sole();
    expect($unlock->approver->is($this->saida))->toBeTrue();

    Notification::assertSentTo($this->saida, UnlockRequestedNotification::class, function (UnlockRequestedNotification $notification) use ($unlock) {
        $message = $notification->toApns($this->saida);

        return $message->title === 'Alfonso pide usar Instagram' && str_ends_with((string) $message->url, '://permiso/'.$unlock->id);
    });
    Notification::assertNotSentTo($this->alfonso, UnlockRequestedNotification::class);
});

it('names the group when the phone could not tell the app', function () {
    $this->actingAs($this->alfonso)->postJson(route('api.unlock-requests.store'), ['group' => 'Redes'])->assertCreated();

    Notification::assertSentTo($this->saida, UnlockRequestedNotification::class, fn ($notification) => $notification->toApns($this->saida)->title === 'Alfonso pide usar Redes');
});

it('does not notify twice while the same request waits', function () {
    $first = $this->actingAs($this->alfonso)->postJson(route('api.unlock-requests.store'), ['group' => 'Redes', 'app' => 'Instagram'])->json('data.id');
    $second = $this->actingAs($this->alfonso)->postJson(route('api.unlock-requests.store'), ['group' => 'Redes', 'app' => 'Instagram'])->assertOk()->json('data.id');

    expect($second)->toBe($first);
    Notification::assertSentToTimes($this->saida, UnlockRequestedNotification::class, 1);
});

it('says how long is asked for', function (int $minutes, string $title) {
    $this->actingAs($this->alfonso)
        ->postJson(route('api.unlock-requests.store'), ['group' => 'Mac', 'app' => 'example.com', 'minutes' => $minutes])
        ->assertCreated()
        ->assertJsonPath('data.minutes', $minutes);

    Notification::assertSentTo($this->saida, UnlockRequestedNotification::class, fn ($notification) => $notification->toApns($this->saida)->title === $title);
})->with([
    [15, 'Alfonso pide usar example.com por 15 minutos'],
    [60, 'Alfonso pide usar example.com por 1 hora'],
]);

it('updates the waiting request when the time asked for changes', function () {
    $ask = fn (?int $minutes) => $this->actingAs($this->alfonso)
        ->postJson(route('api.unlock-requests.store'), ['group' => 'Mac', 'app' => 'example.com', 'minutes' => $minutes])->json('data');

    $first = $ask(15);
    $ask(15);
    $ask(null);
    Notification::assertSentToTimes($this->saida, UnlockRequestedNotification::class, 1);

    expect($ask(30))->toMatchArray(['id' => $first['id'], 'minutes' => 30]);
    Notification::assertSentToTimes($this->saida, UnlockRequestedNotification::class, 2);
});

it('carries a message to the other parent', function () {
    $ask = fn (?string $message) => $this->actingAs($this->alfonso)
        ->postJson(route('api.unlock-requests.store'), ['group' => 'Redes', 'app' => 'Instagram', 'minutes' => 15, 'message' => $message])->json('data');

    $first = $ask('Es para contestar un mensaje');
    expect($first['message'])->toBe('Es para contestar un mensaje');
    Notification::assertSentTo($this->saida, UnlockRequestedNotification::class, fn ($notification) => $notification->toApns($this->saida)->body === 'Es para contestar un mensaje');

    $ask(null);
    Notification::assertSentToTimes($this->saida, UnlockRequestedNotification::class, 1);

    expect($ask('Ya casi acabo'))->toMatchArray(['id' => $first['id'], 'message' => 'Ya casi acabo']);
    Notification::assertSentToTimes($this->saida, UnlockRequestedNotification::class, 2);
});

it('refuses a message that is too long', function () {
    $this->actingAs($this->alfonso)
        ->postJson(route('api.unlock-requests.store'), ['group' => 'Redes', 'message' => str_repeat('a', 201)])
        ->assertJsonValidationErrorFor('message');
});

it('frees the app for the minutes given and wakes the asking phone', function () {
    $this->travelTo(now()->setTime(15, 0));
    $unlock = UnlockRequest::factory()->for($this->alfonso, 'requester')->for($this->saida, 'approver')->create();

    $this->actingAs($this->saida)
        ->postJson(route('api.unlock-requests.answer', $unlock), ['minutes' => 30])
        ->assertOk()
        ->assertJsonPath('data.status', 'approved');

    expect($unlock->fresh()->until->equalTo(now()->addMinutes(30)))->toBeTrue();

    Notification::assertSentTo($this->alfonso, UnlockAnsweredNotification::class, function (UnlockAnsweredNotification $notification) {
        $message = $notification->toApns($this->alfonso);

        return $message->title === 'Saida te dio 30 minutos' && $message->wakesApp && $message->toPayload()['aps']['content-available'] === 1;
    });
});

it('says no', function () {
    $unlock = UnlockRequest::factory()->for($this->alfonso, 'requester')->for($this->saida, 'approver')->create();

    $this->actingAs($this->saida)->postJson(route('api.unlock-requests.answer', $unlock), ['minutes' => 0])->assertJsonPath('data.status', 'denied');

    expect($unlock->fresh()->until)->toBeNull();
    Notification::assertSentTo($this->alfonso, UnlockAnsweredNotification::class, fn ($notification) => $notification->toApns($this->alfonso)->title === 'Saida dijo que no');
});

it('never lets the asking parent answer their own request', function () {
    $unlock = UnlockRequest::factory()->for($this->alfonso, 'requester')->for($this->saida, 'approver')->create();

    $this->actingAs($this->alfonso)->postJson(route('api.unlock-requests.answer', $unlock), ['minutes' => 60])->assertForbidden();

    expect($unlock->fresh()->status)->toBe('pending');
});

it('refuses answering twice or after it expired', function () {
    $unlock = UnlockRequest::factory()->for($this->alfonso, 'requester')->for($this->saida, 'approver')->create();
    $this->actingAs($this->saida)->postJson(route('api.unlock-requests.answer', $unlock), ['minutes' => 15])->assertOk();
    $this->actingAs($this->saida)->postJson(route('api.unlock-requests.answer', $unlock), ['minutes' => 60])->assertConflict();

    $old = UnlockRequest::factory()->for($this->alfonso, 'requester')->for($this->saida, 'approver')->expired()->create();
    $this->actingAs($this->saida)->postJson(route('api.unlock-requests.answer', $old), ['minutes' => 15])->assertConflict();
    $this->actingAs($this->alfonso)->getJson(route('api.unlock-requests.show', $old))->assertJsonPath('data.status', 'expired');
});

it('lists what waits for an answer and what one asked', function () {
    UnlockRequest::factory()->for($this->alfonso, 'requester')->for($this->saida, 'approver')->create();
    UnlockRequest::factory()->for($this->alfonso, 'requester')->for($this->saida, 'approver')->expired()->create();

    $this->actingAs($this->saida)->getJson(route('api.unlock-requests.index'))
        ->assertJsonCount(1, 'data.to_answer')
        ->assertJsonCount(0, 'data.mine');
    $this->actingAs($this->alfonso)->getJson(route('api.unlock-requests.index'))
        ->assertJsonCount(0, 'data.to_answer')
        ->assertJsonCount(2, 'data.mine');
});

it('keeps requests between the two parents', function () {
    $unlock = UnlockRequest::factory()->for($this->alfonso, 'requester')->for($this->saida, 'approver')->create();
    $kid = User::factory()->create(['family_member' => 'regina']);

    $this->actingAs($kid)->getJson(route('api.unlock-requests.index'))->assertForbidden();
    $this->actingAs($kid)->postJson(route('api.unlock-requests.answer', $unlock), ['minutes' => 60])->assertForbidden();
});
