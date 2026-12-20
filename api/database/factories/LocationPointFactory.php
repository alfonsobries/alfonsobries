<?php

declare(strict_types=1);

namespace Database\Factories;

use App\Models\LocationPoint;
use App\Models\User;
use Illuminate\Database\Eloquent\Factories\Factory;
use Illuminate\Support\Str;

/**
 * @extends Factory<LocationPoint>
 */
class LocationPointFactory extends Factory
{
    /**
     * @return array<string, mixed>
     */
    public function definition(): array
    {
        return [
            'user_id' => User::factory(),
            'client_id' => (string) Str::uuid(),
            'kind' => 'move',
            'recorded_at' => now()->subHour(),
            'position' => [
                'latitude' => fake()->latitude(20.6, 20.7),
                'longitude' => fake()->longitude(-103.4, -103.3),
                'accuracy' => 35.0,
            ],
        ];
    }

    public function visit(): static
    {
        return $this->state(fn (): array => ['kind' => 'visit', 'ended_at' => now()]);
    }
}
