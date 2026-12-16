<?php

namespace App\Http\Controllers;

use App\Models\DeviceToken;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Validation\Rule;

class PushTokenController extends Controller
{
    /**
     * Register (or refresh) the push token of the signed-in user's phone.
     */
    public function store(Request $request): JsonResponse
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

        return response()->json(['data' => ['apns_token' => $device->apns_token]], 201);
    }
}
