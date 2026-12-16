<?php

use App\Models\User;

it('authorizes a parent on the shared expenses', function () {
    $this->actingAs(User::factory()->create(['family_member' => 'alfonso']))
        ->postJson(route('api.broadcasting.auth'), ['channel_name' => 'private-expenses', 'socket_id' => '123.456'])
        ->assertOk()
        ->assertJsonStructure(['auth']);
});

it('rejects anyone else', function () {
    $this->actingAs(User::factory()->create(['family_member' => null]))
        ->postJson(route('api.broadcasting.auth'), ['channel_name' => 'private-expenses', 'socket_id' => '123.456'])
        ->assertForbidden();
});

it('keeps each home chat to its owner', function () {
    $alfonso = User::factory()->create(['family_member' => 'alfonso']);
    $saida = User::factory()->create(['family_member' => 'saida']);

    $this->actingAs($alfonso)
        ->postJson(route('api.broadcasting.auth'), ['channel_name' => "private-home.{$saida->id}", 'socket_id' => '123.456'])
        ->assertForbidden();
});

it('requires authentication to authorize a channel', function () {
    $this->postJson(route('api.broadcasting.auth'), ['channel_name' => 'private-expenses', 'socket_id' => '123.456'])
        ->assertUnauthorized();
});
