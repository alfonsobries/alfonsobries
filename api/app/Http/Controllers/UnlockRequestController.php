<?php

declare(strict_types=1);

namespace App\Http\Controllers;

use App\Models\UnlockRequest;
use App\Notifications\UnlockAnsweredNotification;
use App\Notifications\UnlockRequestedNotification;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;

/**
 * A parent asks the other for time on an app their phone blocks; the other
 * says how long, or no.
 */
class UnlockRequestController extends Controller
{
    /** The longest a single answer frees an app for. */
    private const int MAX_MINUTES = 24 * 60;

    /**
     * Requests waiting for the signed-in parent's answer, and their own from
     * the last day.
     */
    public function index(Request $request): JsonResponse
    {
        $user = $request->user();

        $toAnswer = UnlockRequest::query()->with('requester')->whereBelongsTo($user, 'approver')->waiting()->latest()->get();
        $mine = UnlockRequest::query()->with('requester')->whereBelongsTo($user, 'requester')
            ->where('created_at', '>', now()->subDay())->latest()->limit(50)->get();

        return response()->json(['data' => [
            'to_answer' => $toAnswer->map->toPayload()->all(),
            'mine' => $mine->map->toPayload()->all(),
        ]]);
    }

    /**
     * Asks the other parent. Asking again for the same app while the first
     * request still waits returns that one, and only notifies again when the
     * time asked for or the message changed.
     */
    public function store(Request $request): JsonResponse
    {
        $validated = $request->validate([
            'group' => ['required', 'string', 'max:80'],
            'app' => ['nullable', 'string', 'max:80'],
            'minutes' => ['nullable', 'integer', 'min:1', 'max:'.self::MAX_MINUTES],
            'message' => ['nullable', 'string', 'max:200'],
        ]);

        $user = $request->user();
        $approver = $user->partner();

        if ($approver === null) {
            return response()->json(['message' => __('blocking.no_partner')], 422);
        }

        $existing = UnlockRequest::query()->whereBelongsTo($user, 'requester')->waiting()
            ->where('group_name', $validated['group'])
            ->where('app_name', $validated['app'] ?? null)
            ->first();

        $minutes = isset($validated['minutes']) ? (int) $validated['minutes'] : null;

        if ($existing !== null) {
            $existing->fill(array_filter(['minutes' => $minutes, 'message' => $validated['message'] ?? null], fn (int|string|null $value): bool => $value !== null));

            if ($existing->isDirty()) {
                $existing->save();
                $approver->notify(new UnlockRequestedNotification($existing));
            }

            return response()->json(['data' => $existing->load('requester')->toPayload()]);
        }

        $unlock = UnlockRequest::query()->create([
            'requester_id' => $user->id,
            'approver_id' => $approver->id,
            'group_name' => $validated['group'],
            'app_name' => $validated['app'] ?? null,
            'minutes' => $minutes,
            'message' => $validated['message'] ?? null,
            'status' => UnlockRequest::PENDING,
            'expires_at' => now()->addMinutes(UnlockRequest::MINUTES_TO_ANSWER),
        ]);

        $approver->notify(new UnlockRequestedNotification($unlock));

        return response()->json(['data' => $unlock->load('requester')->toPayload()], 201);
    }

    public function show(UnlockRequest $unlockRequest): JsonResponse
    {
        $this->authorize('view', $unlockRequest);

        return response()->json(['data' => $unlockRequest->load('requester')->toPayload()]);
    }

    /**
     * Frees the app for `minutes`, or says no when `minutes` is 0.
     */
    public function answer(Request $request, UnlockRequest $unlockRequest): JsonResponse
    {
        $this->authorize('answer', $unlockRequest);

        $validated = $request->validate([
            'minutes' => ['required', 'integer', 'min:0', 'max:'.self::MAX_MINUTES],
        ]);

        if (! $unlockRequest->isWaiting()) {
            return response()->json(['message' => __('blocking.already_answered')], 409);
        }

        $minutes = (int) $validated['minutes'];

        $unlockRequest->update([
            'status' => $minutes > 0 ? UnlockRequest::APPROVED : UnlockRequest::DENIED,
            'until' => $minutes > 0 ? now()->addMinutes($minutes) : null,
            'answered_at' => now(),
        ]);

        $unlockRequest->requester->notify(new UnlockAnsweredNotification($unlockRequest));

        return response()->json(['data' => $unlockRequest->load('requester')->toPayload()]);
    }
}
