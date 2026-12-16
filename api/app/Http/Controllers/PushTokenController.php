<?php

namespace App\Http\Controllers;

use App\Models\DeviceToken;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Validation\Rule;
use NotificationChannels\Expo\ExpoPushToken;

class PushTokenController extends Controller
{
    /**
     * Register (or refresh) the push token of the signed-in user's phone.
     */
    public function store(Request $request): JsonResponse
    {
        if ($request->has('apns_token')) {
            return $this->storeApns($request);
        }

        $validated = $request->validate([
            'token' => ['required', ExpoPushToken::rule()],
            'platform' => ['nullable', 'string', 'max:20'],
        ]);

        $device = DeviceToken::updateOrCreate(
            ['expo_token' => $validated['token']],
            [
                'user_id' => $request->user()->id,
                'platform' => $validated['platform'] ?? null,
                'last_used_at' => now(),
            ],
        );

        return response()->json([
            'data' => ['expo_token' => (string) $device->expo_token],
        ], 201);
    }

    private function storeApns(Request $request): JsonResponse
    {
        $validated = $request->validate([
            'apns_token' => ['required', 'string', 'regex:/^[0-9a-f]{64,200}$/'],
            'environment' => ['required', Rule::in(['production', 'development'])],
        ]);

        $device = DeviceToken::updateOrCreate(
            ['apns_token' => $validated['apns_token']],
            [
                'user_id' => $request->user()->id,
                'apns_environment' => $validated['environment'],
                'platform' => 'ios',
                'last_used_at' => now(),
            ],
        );

        // The same phone's token from before it talked to Apple directly would
        // deliver every notification twice.
        $request->user()->deviceTokens()->whereNotNull('expo_token')->delete();

        return response()->json(['data' => ['apns_token' => $device->apns_token]], 201);
    }
}
