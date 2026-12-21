<?php

declare(strict_types=1);

namespace App\Http\Controllers;

use App\Models\Routine;
use App\Models\RoutineDay;
use App\Notifications\RoutineChangedNotification;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;
use Illuminate\Validation\Rule;

/** The signed-in parent's routines, the same on each of their devices. */
class RoutineController extends Controller
{
    public function show(Request $request, string $routine): JsonResponse
    {
        $found = $this->routine($request, $routine);

        return response()->json(['data' => [
            'settings' => $found->settings,
            'days' => $found->days()->orderBy('day')->get()->map->toPayload()->all(),
        ]]);
    }

    public function update(Request $request, string $routine): JsonResponse
    {
        $settings = $request->validate([
            'weekdays' => ['required', 'array', 'min:1'],
            'weekdays.*' => ['integer', 'between:0,6', 'distinct'],
            'morning' => ['required', 'integer', 'between:0,1439'],
            'start' => ['required', 'integer', 'between:0,1439'],
            'length' => ['required', 'integer', 'between:5,240'],
            'warnings' => ['present', 'array', 'max:5'],
            'warnings.*' => ['integer', 'between:1,240'],
            'phrases' => ['nullable', 'array', 'max:100'],
            'phrases.*' => ['string', 'max:500'],
            'emergency' => ['nullable', 'string', 'max:2000'],
        ]);

        $this->routine($request, $routine)->update(['settings' => $settings]);

        return response()->json(['data' => $settings]);
    }

    /**
     * A device tells what it knows of a day. The first answer stays: another
     * device that was offline can't replace it.
     */
    public function day(Request $request, string $routine, string $day): JsonResponse
    {
        $validated = $request->validate([
            'start_minutes' => ['nullable', 'integer', 'between:0,1439'],
            'is_seen' => ['required', 'boolean'],
            'started_at' => ['nullable', 'date'],
            'outcome' => ['nullable', Rule::in(RoutineDay::OUTCOMES)],
            'reason' => ['nullable', 'string', 'max:20'],
            'finished_at' => ['nullable', 'date'],
        ]);

        $found = $this->routine($request, $routine);

        $stored = DB::transaction(function () use ($found, $day, $validated): RoutineDay {
            Routine::query()->whereKey($found->id)->lockForUpdate()->first();
            $record = $found->days()->firstOrNew(['day' => $day]);

            if ($record->outcome === null) {
                $record->fill([
                    ...$validated,
                    'start_minutes' => $validated['start_minutes'] ?? $record->start_minutes,
                    'is_seen' => $validated['is_seen'] || $record->is_seen,
                    'started_at' => $record->started_at ?? $validated['started_at'] ?? null,
                ])->save();
            }

            return $record;
        });

        // What moves or ends the pause of the phone's apps.
        if ($stored->wasRecentlyCreated || $stored->wasChanged(['start_minutes', 'outcome'])) {
            $request->user()->notify(new RoutineChangedNotification);
        }

        return response()->json(['data' => $stored->toPayload()]);
    }

    private function routine(Request $request, string $name): Routine
    {
        return Routine::query()->firstOrCreate(['user_id' => $request->user()->id, 'name' => $name]);
    }
}
