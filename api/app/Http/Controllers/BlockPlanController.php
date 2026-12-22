<?php

declare(strict_types=1);

namespace App\Http\Controllers;

use App\Models\BlockPlan;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\DB;

/** The signed-in parent's own block plan. Nobody else's can be asked for. */
class BlockPlanController extends Controller
{
    /** The plan, or only its version when the device already has it. */
    public function show(Request $request): JsonResponse
    {
        $validated = $request->validate(['version' => ['nullable', 'integer', 'min:0']]);
        $found = BlockPlan::query()->whereBelongsTo($request->user())->first() ?? new BlockPlan;
        $isKnown = isset($validated['version']) && (int) $validated['version'] === $found->version;

        return response()->json(['data' => ['version' => $found->version, 'plan' => $isKnown ? null : $found->plan]]);
    }

    /** A device that didn't have the last version has to read it before writing. */
    public function update(Request $request): JsonResponse
    {
        $validated = $request->validate([
            'base' => ['required', 'integer', 'min:0'],
            'plan' => ['required', 'string', 'json', 'max:3000000'],
        ]);

        $user = $request->user();
        BlockPlan::query()->firstOrCreate(['user_id' => $user->id]);

        $version = DB::transaction(function () use ($user, $validated): ?int {
            $found = BlockPlan::query()->whereBelongsTo($user)->lockForUpdate()->firstOrFail();

            if ($found->version !== (int) $validated['base']) {
                return null;
            }

            $found->update(['version' => $found->version + 1, 'plan' => $validated['plan']]);

            return $found->version;
        });

        return $version === null
            ? response()->json(['message' => __('blocking.plan_changed')], 409)
            : response()->json(['data' => ['version' => $version, 'plan' => null]]);
    }
}
