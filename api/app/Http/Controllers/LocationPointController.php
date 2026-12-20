<?php

declare(strict_types=1);

namespace App\Http\Controllers;

use App\Models\LocationPoint;
use Carbon\CarbonImmutable;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Validation\Rule;

/**
 * The signed-in person's own location history. It is only ever written or
 * deleted here, never read back: the coordinates stay where they are kept.
 */
class LocationPointController extends Controller
{
    private const int MAX_BATCH = 500;

    /**
     * Saves points sent by the phone. Sending one again (a retry after a lost
     * answer) updates it instead of adding it twice, which is also how a visit
     * gets its end.
     */
    public function store(Request $request): JsonResponse
    {
        $validated = $request->validate([
            'points' => ['required', 'array', 'min:1', 'max:'.self::MAX_BATCH],
            'points.*.id' => ['required', 'uuid'],
            'points.*.kind' => ['required', Rule::in(LocationPoint::KINDS)],
            'points.*.recorded_at' => ['required', 'date'],
            'points.*.ended_at' => ['nullable', 'date'],
            'points.*.latitude' => ['required', 'numeric', 'between:-90,90'],
            'points.*.longitude' => ['required', 'numeric', 'between:-180,180'],
            'points.*.accuracy' => ['required', 'numeric', 'min:0'],
        ]);

        $user = $request->user();

        foreach ($validated['points'] as $point) {
            $user->locationPoints()->updateOrCreate(
                ['client_id' => $point['id']],
                [
                    'kind' => $point['kind'],
                    'recorded_at' => $this->instant($point['recorded_at']),
                    'ended_at' => isset($point['ended_at']) ? $this->instant($point['ended_at']) : null,
                    'position' => [
                        'latitude' => (float) $point['latitude'],
                        'longitude' => (float) $point['longitude'],
                        'accuracy' => (float) $point['accuracy'],
                    ],
                ],
            );
        }

        return response()->json(['data' => ['saved' => count($validated['points'])]], 201);
    }

    /**
     * Deletes the whole history, or only between `from` and `to`.
     */
    public function destroy(Request $request): JsonResponse
    {
        $validated = $request->validate([
            'from' => ['nullable', 'date', 'required_with:to'],
            'to' => ['nullable', 'date', 'required_with:from', 'after:from'],
        ]);

        $query = $request->user()->locationPoints();

        if (isset($validated['from'], $validated['to'])) {
            $query->whereBetween('recorded_at', [$this->instant($validated['from']), $this->instant($validated['to'])]);
        }

        return response()->json(['data' => ['deleted' => $query->delete()]]);
    }

    /**
     * Dates arrive with the phone's offset; they are kept in the app's time zone,
     * which is how the database stores and compares them.
     */
    private function instant(string $value): CarbonImmutable
    {
        return CarbonImmutable::parse($value)->setTimezone(config('app.timezone'));
    }
}
