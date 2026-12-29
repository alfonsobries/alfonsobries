<?php

use App\Models\Conversation;
use Illuminate\Support\Facades\Broadcast;

/*
|--------------------------------------------------------------------------
| Broadcast Channels
|--------------------------------------------------------------------------
|
| Here you may register all of the event broadcasting channels that your
| application supports. The given channel authorization callbacks are
| used to check if an authenticated user can listen to the channel.
|
*/

Broadcast::channel('App.Models.User.{id}', function ($user, $id) {
    return (int) $user->id === (int) $id;
});

// Assistant replies stream here. Conversations are personal, so only the
// owner may subscribe.
Broadcast::channel('conversation.{id}', function ($user, $id) {
    return $user->isFamilyMember()
        && Conversation::whereKey($id)->where('user_id', $user->id)->exists();
});

// A person's home chat — their own turns and the assistant's answers.
Broadcast::channel('home.{id}', function ($user, $id) {
    return $user->isParent() && (int) $user->id === (int) $id;
});

// The couple's shared expenses: any change from either partner.
Broadcast::channel('expenses', function ($user) {
    return $user->isParent();
});

// The couple's shared savings.
Broadcast::channel('savings', function ($user) {
    return $user->isParent();
});

// The family's documents.
Broadcast::channel('wallet', function ($user) {
    return $user->isParent();
});

// The children's piggy banks.
Broadcast::channel('piggy', function ($user) {
    return $user->isParent();
});
