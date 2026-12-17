<?php

declare(strict_types=1);

namespace App\Http\Controllers;

use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;

/**
 * Where Alfonso's Mac is on his private network. The password isn't here: the Mac gives it to his phone.
 */
class MachineController extends Controller
{
    public function __invoke(Request $request): JsonResponse
    {
        $url = config('services.machine.url');

        abort_if(! $request->user()->isAlfonso() || blank($url), 404);

        return response()->json(['data' => ['url' => $url]]);
    }
}
