<?php

declare(strict_types=1);

use App\Models\User;
use Illuminate\Support\Facades\DB;

beforeEach(function (): void {
    $this->alfonso = User::factory()->create(['family_member' => 'alfonso']);
    $this->saida = User::factory()->create(['family_member' => 'saida']);
    $this->plan = json_encode(['groups' => [['name' => 'Foco', 'sites' => ['example.com']]]]);
});

it('starts empty', function (): void {
    $this->actingAs($this->alfonso)->getJson(route('api.block-plan.show'))->assertOk()->assertExactJson(['data' => ['version' => 0, 'plan' => null]]);
});

it('gives each device the same plan', function (): void {
    $this->actingAs($this->alfonso)->putJson(route('api.block-plan.update'), ['base' => 0, 'plan' => $this->plan])->assertOk()->assertJsonPath('data.version', 1);
    $this->actingAs($this->alfonso)->getJson(route('api.block-plan.show', ['version' => 0]))->assertJsonPath('data.plan', $this->plan);
    $this->actingAs($this->alfonso)->getJson(route('api.block-plan.show', ['version' => 1]))->assertExactJson(['data' => ['version' => 1, 'plan' => null]]);
});

it('never replaces a version the device has not seen', function (): void {
    $this->actingAs($this->alfonso)->putJson(route('api.block-plan.update'), ['base' => 0, 'plan' => $this->plan])->assertOk();
    $this->actingAs($this->alfonso)->putJson(route('api.block-plan.update'), ['base' => 0, 'plan' => '{"groups":[]}'])->assertConflict();
    $this->actingAs($this->alfonso)->getJson(route('api.block-plan.show'))->assertJsonPath('data.plan', $this->plan);
});

it('keeps it encrypted and to its owner', function (): void {
    $this->actingAs($this->alfonso)->putJson(route('api.block-plan.update'), ['base' => 0, 'plan' => $this->plan])->assertOk();

    expect(DB::table('block_plans')->value('plan'))->not->toContain('example');
    $this->actingAs($this->saida)->getJson(route('api.block-plan.show'))->assertExactJson(['data' => ['version' => 0, 'plan' => null]]);
});

it('refuses what is not a plan and who is not a parent', function (): void {
    $this->actingAs($this->alfonso)->putJson(route('api.block-plan.update'), ['base' => 0, 'plan' => 'nope'])->assertJsonValidationErrors('plan');
    $this->actingAs(User::factory()->create(['family_member' => null]))->getJson(route('api.block-plan.show'))->assertForbidden();
});
