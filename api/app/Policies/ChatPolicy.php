<?php

declare(strict_types=1);

namespace App\Policies;

use App\Models\Chat;
use App\Models\User;

/**
 * Chats are personal: not even the other half of the couple sees them.
 */
class ChatPolicy
{
    public function view(User $user, Chat $chat): bool
    {
        return $this->owns($user, $chat);
    }

    public function update(User $user, Chat $chat): bool
    {
        return $this->owns($user, $chat);
    }

    public function delete(User $user, Chat $chat): bool
    {
        return $this->owns($user, $chat);
    }

    private function owns(User $user, Chat $chat): bool
    {
        return $user->isParent() && $chat->user_id === $user->id;
    }
}
