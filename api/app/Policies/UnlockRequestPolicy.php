<?php

declare(strict_types=1);

namespace App\Policies;

use App\Models\UnlockRequest;
use App\Models\User;

class UnlockRequestPolicy
{
    /** Each side sees its own requests: the one who asked and the one asked. */
    public function view(User $user, UnlockRequest $request): bool
    {
        return $user->is($request->requester) || $user->is($request->approver);
    }

    /** Only the one asked answers, never the one asking. */
    public function answer(User $user, UnlockRequest $request): bool
    {
        return $user->is($request->approver) && ! $user->is($request->requester);
    }
}
