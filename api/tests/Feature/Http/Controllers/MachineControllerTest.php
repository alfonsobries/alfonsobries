<?php

declare(strict_types=1);

use App\Models\User;

it('tells Alfonso where his Mac is', function (): void {
    config(['services.machine.url' => 'http://mac.example.ts.net:8712']);

    $this->actingAs(User::factory()->create(['family_member' => 'alfonso']))
        ->getJson(route('api.machine.show'))
        ->assertOk()
        ->assertExactJson(['data' => ['url' => 'http://mac.example.ts.net:8712']]);
});

it('tells nobody else', function (): void {
    config(['services.machine.url' => 'http://mac.example.ts.net:8712']);

    $this->getJson(route('api.machine.show'))->assertUnauthorized();
    $this->actingAs(User::factory()->create(['family_member' => 'saida']))
        ->getJson(route('api.machine.show'))
        ->assertNotFound();
});

it('has nothing to tell without a Mac', function (): void {
    config(['services.machine.url' => null]);

    $this->actingAs(User::factory()->create(['family_member' => 'alfonso']))
        ->getJson(route('api.machine.show'))
        ->assertNotFound();
});
