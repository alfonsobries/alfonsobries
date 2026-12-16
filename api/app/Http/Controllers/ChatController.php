<?php

declare(strict_types=1);

namespace App\Http\Controllers;

use App\Models\Chat;
use App\Models\HomeMessage;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;

class ChatController extends Controller
{
    private const LIST_LIMIT = 200;

    private const PAGE_SIZE = 40;

    /**
     * The person's chats, latest activity first, optionally only the ones that
     * mention something.
     */
    public function index(Request $request): JsonResponse
    {
        $this->authorize('useHome');

        $validated = $request->validate(['search' => ['nullable', 'string', 'max:80']]);
        $search = trim((string) ($validated['search'] ?? ''));

        $chats = $request->user()->chats()
            ->has('messages')
            ->with(['firstMessage', 'lastMessage'])
            ->when($search !== '', fn (Builder $query) => $query->where(fn (Builder $inner) => $inner
                ->where('title', 'like', "%{$search}%")
                ->orWhereHas('messages', fn (Builder $messages) => $messages
                    ->where('content', 'like', "%{$search}%")
                    ->orWhere('transcript', 'like', "%{$search}%"))))
            ->latest('last_message_at')
            ->limit(self::LIST_LIMIT)
            ->get()
            ->map(fn (Chat $chat): array => $chat->toApiPayload());

        return response()->json(['data' => $chats]);
    }

    /**
     * A chat's messages, newest first, a page at a time (`before` is the
     * oldest id already on screen).
     */
    public function messages(Request $request, Chat $chat): JsonResponse
    {
        $this->authorize('view', $chat);

        $validated = $request->validate(['before' => ['nullable', 'integer']]);

        $messages = $chat->messages()
            ->with(['chat', 'media', 'expenses.category', 'expenses.account'])
            ->when($validated['before'] ?? null, fn (Builder $query, int $before) => $query->where('id', '<', $before))
            ->latest('id')
            ->limit(self::PAGE_SIZE + 1)
            ->get();

        return response()->json([
            'data' => $messages->take(self::PAGE_SIZE)->map(fn (HomeMessage $message): array => $message->toApiPayload())->values(),
            'has_more' => $messages->count() > self::PAGE_SIZE,
        ]);
    }

    public function update(Request $request, Chat $chat): JsonResponse
    {
        $this->authorize('update', $chat);

        $chat->update($request->validate(['title' => ['required', 'string', 'max:80']]));

        return response()->json(['data' => $chat->load(['firstMessage', 'lastMessage'])->toApiPayload()]);
    }

    /**
     * Removes the chat from the list. The expenses recorded in it stay.
     */
    public function destroy(Chat $chat): JsonResponse
    {
        $this->authorize('delete', $chat);

        $chat->delete();

        return response()->json(['data' => null]);
    }
}
