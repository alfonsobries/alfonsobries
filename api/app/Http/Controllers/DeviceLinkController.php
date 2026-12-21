<?php

declare(strict_types=1);

namespace App\Http\Controllers;

use App\Models\User;
use App\Services\DeviceLinks;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;

/**
 * Signs in a device that has no Apple sign-in of its own: it shows a code and
 * a parent approves it from their phone.
 */
class DeviceLinkController extends Controller
{
    public function __construct(private readonly DeviceLinks $links) {}

    /** The new device asks for a code to show. Only it gets the secret. */
    public function store(Request $request): JsonResponse
    {
        $validated = $request->validate(['name' => ['required', 'string', 'max:60']]);

        return response()->json(['data' => $this->links->open($validated['name'])], 201);
    }

    /** What the phone shows before approving. */
    public function show(string $code): JsonResponse
    {
        $link = $this->links->find($code);

        if ($link === null) {
            return $this->expired();
        }

        return response()->json(['data' => ['code' => strtoupper($code), 'name' => $link['name']]]);
    }

    public function approve(Request $request, string $code): JsonResponse
    {
        if (! $this->links->approve($code, $request->user())) {
            return $this->expired();
        }

        return response()->json(['data' => ['approved' => true]]);
    }

    /** The new device trades its secret for a session, once, after the approval. */
    public function claim(Request $request, string $code): JsonResponse
    {
        $validated = $request->validate(['secret' => ['required', 'string', 'max:100']]);

        $claimed = $this->links->claim($code, $validated['secret']);

        if ($claimed === null) {
            return $this->expired();
        }

        if (! $claimed['user'] instanceof User) {
            return response()->json(['data' => ['approved' => false]], 202);
        }

        return response()->json([
            'token' => $claimed['user']->createToken($claimed['name'])->plainTextToken,
            'token_type' => 'Bearer',
            'user' => $claimed['user']->only(['id', 'name', 'email', 'family_member']),
        ]);
    }

    private function expired(): JsonResponse
    {
        return response()->json(['message' => __('devices.link_expired')], 404);
    }
}
