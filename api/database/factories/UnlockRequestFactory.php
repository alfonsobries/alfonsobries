<?php

declare(strict_types=1);

namespace Database\Factories;

use App\Models\UnlockRequest;
use App\Models\User;
use Illuminate\Database\Eloquent\Factories\Factory;

/**
 * @extends Factory<UnlockRequest>
 */
class UnlockRequestFactory extends Factory
{
    /**
     * @return array<string, mixed>
     */
    public function definition(): array
    {
        return [
            'requester_id' => User::factory(),
            'approver_id' => User::factory(),
            'group_name' => 'Redes',
            'app_name' => 'Instagram',
            'status' => UnlockRequest::PENDING,
            'expires_at' => now()->addMinutes(UnlockRequest::MINUTES_TO_ANSWER),
        ];
    }

    public function expired(): static
    {
        return $this->state(['expires_at' => now()->subMinute()]);
    }
}
