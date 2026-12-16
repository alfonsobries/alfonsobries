<?php

declare(strict_types=1);

namespace Database\Factories;

use App\Models\Chat;
use App\Models\User;
use Illuminate\Database\Eloquent\Factories\Factory;

/**
 * @extends Factory<Chat>
 */
class ChatFactory extends Factory
{
    /**
     * @return array<string, mixed>
     */
    public function definition(): array
    {
        return [
            'user_id' => User::factory(),
            'title' => fake()->randomElement(['Súper de la semana', 'Viaje a Oaxaca', 'Ideas para cenar']),
            'is_main' => false,
            'last_message_at' => now(),
        ];
    }
}
