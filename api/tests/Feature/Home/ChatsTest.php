<?php

use App\AI\ChatTitler;
use App\AI\Home\HomeAgent;
use App\Events\ChatUpdated;
use App\Events\ExpensesChanged;
use App\Events\HomeMessageStreamed;
use App\Events\HomeMessageUpdated;
use App\Models\Chat;
use App\Models\Expense;
use App\Models\HomeMessage;
use App\Models\User;
use App\Services\HomeReplyStream;
use Illuminate\Support\Facades\Event;
use Illuminate\Support\Str;
use Laravel\Ai\Streaming\Events\TextDelta;

beforeEach(function () {
    Event::fake([HomeMessageUpdated::class, HomeMessageStreamed::class, ChatUpdated::class, ExpensesChanged::class]);
    ChatTitler::fake(['"Viaje a Oaxaca."']);
    $this->alfonso = User::factory()->create(['family_member' => 'alfonso']);
});

it('starts a chat with the id the app chose and names it', function () {
    HomeAgent::fake(['Claro, te ayudo.']);
    $uuid = (string) Str::uuid7();

    $this->actingAs($this->alfonso)
        ->postJson(route('api.home.messages.store'), ['content' => 'Planea un viaje a Oaxaca', 'chat_id' => $uuid])
        ->assertCreated()
        ->assertJsonPath('data.message.chat_id', $uuid)
        ->assertJsonPath('data.reply.chat_id', $uuid);

    $this->actingAs($this->alfonso)
        ->getJson(route('api.chats.index'))
        ->assertOk()
        ->assertJsonCount(1, 'data')
        ->assertJsonPath('data.0.id', $uuid)
        ->assertJsonPath('data.0.title', 'Viaje a Oaxaca')
        ->assertJsonPath('data.0.preview', 'Claro, te ayudo.');

    Event::assertDispatched(ChatUpdated::class);
});

it('keeps each chat to its own history', function () {
    $other = Chat::factory()->create(['user_id' => $this->alfonso->id]);
    HomeMessage::factory()->create(['user_id' => $this->alfonso->id, 'chat_id' => $other->id, 'content' => 'algo de otro chat']);
    HomeAgent::fake(['Hola']);

    $this->actingAs($this->alfonso)
        ->postJson(route('api.home.messages.store'), ['content' => 'hola', 'chat_id' => (string) Str::uuid7()])
        ->assertCreated();

    HomeAgent::assertPrompted(fn ($prompt): bool => collect($prompt->agent->messages())->isEmpty());
});

it('puts messages that name no chat in the main one', function () {
    HomeAgent::fake(['Uno', 'Dos']);

    $this->actingAs($this->alfonso)->postJson(route('api.home.messages.store'), ['content' => '50 de café'])->assertCreated();
    $this->actingAs($this->alfonso)->postJson(route('api.home.messages.store'), ['content' => '60 de pan'])->assertCreated();

    expect(Chat::sole()->is_main)->toBeTrue()
        ->and(Chat::sole()->messages()->count())->toBe(4);
});

it('finds chats by what was said in them', function () {
    $match = Chat::factory()->create(['user_id' => $this->alfonso->id, 'title' => 'Cena']);
    HomeMessage::factory()->create(['user_id' => $this->alfonso->id, 'chat_id' => $match->id, 'content' => 'receta de mole negro']);
    $miss = Chat::factory()->create(['user_id' => $this->alfonso->id, 'title' => 'Otro']);
    HomeMessage::factory()->create(['user_id' => $this->alfonso->id, 'chat_id' => $miss->id, 'content' => 'hola']);

    $this->actingAs($this->alfonso)
        ->getJson(route('api.chats.index', ['search' => 'mole']))
        ->assertJsonCount(1, 'data')
        ->assertJsonPath('data.0.id', $match->uuid);
});

it('renames and deletes a chat but keeps its expenses', function () {
    $chat = Chat::factory()->create(['user_id' => $this->alfonso->id]);
    $message = HomeMessage::factory()->create(['user_id' => $this->alfonso->id, 'chat_id' => $chat->id]);
    Expense::factory()->create(['home_message_id' => $message->id]);

    $this->actingAs($this->alfonso)
        ->patchJson(route('api.chats.update', $chat), ['title' => 'Despensa'])
        ->assertOk()
        ->assertJsonPath('data.title', 'Despensa');

    $this->actingAs($this->alfonso)->deleteJson(route('api.chats.destroy', $chat))->assertOk();
    $this->actingAs($this->alfonso)->getJson(route('api.chats.index'))->assertJsonCount(0, 'data');

    expect(Expense::count())->toBe(1);

    $this->actingAs($this->alfonso)
        ->postJson(route('api.home.messages.store'), ['content' => 'hola', 'chat_id' => $chat->uuid])
        ->assertNotFound();
});

it('keeps chats away from everyone else', function () {
    $saida = User::factory()->create(['family_member' => 'saida']);
    $chat = Chat::factory()->create(['user_id' => $saida->id]);

    $this->actingAs($this->alfonso)->getJson(route('api.chats.messages', $chat))->assertForbidden();
    $this->actingAs($this->alfonso)->patchJson(route('api.chats.update', $chat), ['title' => 'x'])->assertForbidden();
    $this->actingAs($this->alfonso)->deleteJson(route('api.chats.destroy', $chat))->assertForbidden();
    $this->actingAs($this->alfonso)
        ->postJson(route('api.home.messages.store'), ['content' => 'hola', 'chat_id' => $chat->uuid])
        ->assertForbidden();
});

it('streams the answer in pieces that fit together', function () {
    HomeAgent::fake(['Cuesta 👍 $50 en Oaxaca']);

    $this->actingAs($this->alfonso)
        ->postJson(route('api.home.messages.store'), ['content' => 'cuánto cuesta'])
        ->assertCreated();

    $text = '';

    Event::assertDispatched(HomeMessageStreamed::class, function (HomeMessageStreamed $event) use (&$text): bool {
        expect($event->offset)->toBe(intdiv(strlen(mb_convert_encoding($text, 'UTF-16LE')), 2));
        $text .= $event->delta;

        return true;
    });

    expect($text)->toBe('Cuesta 👍 $50 en Oaxaca');
});

it('stops writing when asked and keeps what it had', function () {
    $reply = HomeMessage::factory()->pending()->create(['user_id' => $this->alfonso->id]);

    $pieces = function () use ($reply): Generator {
        yield new TextDelta('1', 'm', 'Primera parte', 0);
        $this->actingAs($this->alfonso)->postJson(route('api.home.messages.stop', $reply))->assertOk();
        yield new TextDelta('2', 'm', ' y segunda', 0);
        yield new TextDelta('3', 'm', ' que no llega', 0);
    };

    expect((new HomeReplyStream($reply))->consume($pieces()))->toBe('Primera parte y segunda');
});

it('separates what it says before and after using a tool', function () {
    $reply = HomeMessage::factory()->pending()->create(['user_id' => $this->alfonso->id]);

    $text = (new HomeReplyStream($reply))->consume([
        new TextDelta('1', 'a', 'Déjame ver.', 0),
        new TextDelta('2', 'b', 'Son $50.', 0),
    ]);

    expect($text)->toBe("Déjame ver.\n\nSon $50.");
});

it('retries a failed answer once, unless it already recorded something', function () {
    $chat = Chat::factory()->create(['user_id' => $this->alfonso->id]);
    HomeMessage::factory()->create(['user_id' => $this->alfonso->id, 'chat_id' => $chat->id, 'content' => 'hola']);
    $reply = HomeMessage::factory()->assistant()->create([
        'user_id' => $this->alfonso->id,
        'chat_id' => $chat->id,
        'status' => HomeMessage::STATUS_FAILED,
    ]);
    HomeAgent::fake(['Ahora sí']);

    $this->actingAs($this->alfonso)
        ->postJson(route('api.home.messages.retry', $reply))
        ->assertOk()
        ->assertJsonPath('data.content', 'Ahora sí')
        ->assertJsonPath('data.status', HomeMessage::STATUS_COMPLETED);

    $reply->update(['status' => HomeMessage::STATUS_FAILED]);
    $reply->expenses()->attach(Expense::factory()->create()->id, ['action' => 'created']);

    $this->actingAs($this->alfonso)->postJson(route('api.home.messages.retry', $reply))->assertConflict();
});

it('sends a long answer over the socket without its text', function () {
    $reply = HomeMessage::factory()->assistant()->create(['content' => str_repeat('palabra ', 2000)]);

    $payload = (new HomeMessageUpdated($reply))->broadcastWith();

    expect($payload['truncated'])->toBeTrue()
        ->and($payload['content'])->toBeNull()
        ->and($payload['id'])->toBe($reply->id);
});

it('previews an answer without its markdown', function (): void {
    $chat = Chat::factory()->create(['user_id' => $this->alfonso->id]);
    HomeMessage::factory()->create([
        'user_id' => $this->alfonso->id,
        'chat_id' => $chat->id,
        'role' => 'assistant',
        'content' => "## Resumen\n\n| Mes | Total |\n| --- | --- |\n| Dic | 10 |\n\n- **Súper** en [la tienda](https://example.com)\n\n```php\necho 1;\n```\n\nUsa `pan`.",
    ]);

    $this->actingAs($this->alfonso)
        ->getJson(route('api.chats.index'))
        ->assertOk()
        ->assertJsonPath('data.0.preview', 'Resumen Súper en la tienda Usa pan.');
});
