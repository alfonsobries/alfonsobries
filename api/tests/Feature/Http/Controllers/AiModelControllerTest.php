<?php

use App\AI\ModelCatalog;
use App\Models\User;

it('lists the models cheapest first with the active one', function () {
    $alfonso = User::factory()->create(['family_member' => 'alfonso']);

    $response = $this->actingAs($alfonso)
        ->getJson(route('api.ai-models.index'))
        ->assertOk();

    $chat = $response->json('data.chat');

    expect($chat['active'])->toBe('gpt-5-1');

    $chatIds = array_column($chat['models'], 'id');
    expect($chatIds[0])->toBe('gpt-5-4-mini');
    expect($chatIds)->toContain('claude-haiku-5-5', 'claude-sonnet-5-5');

    // The human-readable comparison the picker renders.
    expect($chat['models'][0])->toHaveKeys(['label', 'cost', 'blurb', 'recommended']);
});

it('switches the active model', function () {
    $alfonso = User::factory()->create(['family_member' => 'alfonso']);

    $this->actingAs($alfonso)
        ->putJson(route('api.ai-models.update'), ['kind' => 'chat', 'id' => 'claude-haiku-5-5'])
        ->assertOk()
        ->assertJsonPath('data.chat.active', 'claude-haiku-5-5');

    expect(ModelCatalog::active('chat')['provider'])->toBe('anthropic');
});

it('rejects an unknown model', function () {
    $alfonso = User::factory()->create(['family_member' => 'alfonso']);

    $this->actingAs($alfonso)
        ->putJson(route('api.ai-models.update'), ['kind' => 'chat', 'id' => 'gpt-99'])
        ->assertUnprocessable();
});

it('is only available to alfonso', function () {
    $saida = User::factory()->create(['family_member' => 'saida']);

    $this->actingAs($saida)
        ->getJson(route('api.ai-models.index'))
        ->assertForbidden();

    $this->actingAs($saida)
        ->putJson(route('api.ai-models.update'), ['kind' => 'chat', 'id' => 'gpt-5-4-mini'])
        ->assertForbidden();
});

it('requires authentication', function () {
    $this->getJson(route('api.ai-models.index'))->assertUnauthorized();
});
