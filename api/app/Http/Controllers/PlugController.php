<?php

declare(strict_types=1);

namespace App\Http\Controllers;

use App\Models\PlugRule;
use App\Models\PlugSetting;
use App\Models\User;
use App\Plugs\PlugException;
use App\Plugs\PlugFailure;
use App\Plugs\Plugs;
use App\Plugs\TuyaClient;
use Closure;
use Illuminate\Contracts\Cache\Repository as Cache;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Support\Collection;
use Illuminate\Validation\Rule;

class PlugController extends Controller
{
    private const int LINK_MINUTES = 5;

    public function __construct(private readonly Plugs $plugs, private readonly TuyaClient $tuya, private readonly Cache $cache) {}

    public function index(): JsonResponse
    {
        if (! $this->plugs->isLinked()) {
            return $this->unlinked();
        }

        return $this->answer(function (): array {
            $plugs = $this->plugs->all();
            $ids = array_column($plugs, 'id');
            $settings = PlugSetting::query()->findMany($ids)->keyBy('plug');
            $rules = PlugRule::query()->whereIn('plug', $ids)->orderBy('id')->get()->groupBy('plug');

            return ['is_linked' => true, 'plugs' => array_map(
                fn (array $plug): array => $this->present($plug, $settings->get($plug['id']), $rules->get($plug['id'], collect())),
                $plugs,
            )];
        });
    }

    public function link(Request $request): JsonResponse
    {
        $code = $request->validate(['user_code' => ['required', 'string', 'alpha_num', 'max:40']])['user_code'];

        return $this->answer(function () use ($code): array {
            $token = $this->tuya->startLink($code);
            $this->cache->put($this->linkKey($token), $code, now()->addMinutes(self::LINK_MINUTES));

            return ['token' => $token, 'qr' => "tuyaSmart--qrLogin?token={$token}", 'expires_at' => now()->addMinutes(self::LINK_MINUTES)->toIso8601String()];
        });
    }

    public function claim(string $token): JsonResponse
    {
        $code = $this->cache->get($this->linkKey($token));

        if (! is_string($code)) {
            return response()->json(['message' => __('plugs.link_expired')], 404);
        }

        return $this->answer(fn (): array => ['is_linked' => $this->tuya->finishLink($token, $code)]);
    }

    public function unlink(): JsonResponse
    {
        $this->tuya->unlink();

        return $this->unlinked();
    }

    public function update(Request $request, string $plug): JsonResponse
    {
        $validated = $request->validate([
            'is_on' => ['sometimes', 'boolean'],
            'icon' => ['sometimes', 'nullable', 'string', 'regex:/^[a-z0-9.]+$/', 'max:40'],
            'off_when_away' => ['sometimes', 'boolean'],
            'away_member' => ['sometimes', 'nullable', Rule::in(User::PARENTS)],
            'timer' => ['sometimes', 'nullable', 'array:minutes,on'],
            'timer.minutes' => ['required_with:timer', 'integer', 'between:1,1440'],
            'timer.on' => ['required_with:timer', 'boolean'],
        ]);

        return $this->answer(function () use ($validated, $plug): array {
            $state = isset($validated['is_on']) ? $this->plugs->switch($plug, $validated['is_on']) : $this->plugs->find($plug);
            $changes = array_intersect_key($validated, ['icon' => true, 'off_when_away' => true, 'away_member' => true]);

            if (array_key_exists('off_when_away', $changes) || array_key_exists('away_member', $changes)) {
                $changes['away_state'] = null;
            }

            if (array_key_exists('timer', $validated)) {
                $timer = $validated['timer'];
                $changes += ['timer_on' => $timer['on'] ?? null, 'timer_at' => $timer === null ? null : now()->addMinutes($timer['minutes'])];
            }

            if ($changes !== []) {
                PlugSetting::query()->updateOrCreate(['plug' => $plug], $changes);
            }

            return $this->present($state, PlugSetting::query()->find($plug), PlugRule::query()->where('plug', $plug)->orderBy('id')->get());
        });
    }

    public function storeRule(Request $request, string $plug): JsonResponse
    {
        $rule = $this->validatedRule($request);

        return $this->answer(function () use ($plug, $rule): array {
            $this->plugs->find($plug);

            return $this->presentRule(PlugRule::query()->create(['plug' => $plug, ...$rule]));
        }, 201);
    }

    public function updateRule(Request $request, PlugRule $rule): JsonResponse
    {
        $rule->update($this->validatedRule($request));

        return response()->json(['data' => $this->presentRule($rule)]);
    }

    public function destroyRule(PlugRule $rule): JsonResponse
    {
        $rule->delete();

        return response()->json(null, 204);
    }

    /** @return array<string, mixed> */
    private function validatedRule(Request $request): array
    {
        $validated = $request->validate([
            'weekdays' => ['required', 'array', 'min:1'],
            'weekdays.*' => ['integer', 'distinct', 'between:0,6'],
            'on_minute' => ['present', 'nullable', 'required_without:off_minute', 'integer', 'between:0,1439'],
            'off_minute' => ['present', 'nullable', 'integer', 'between:0,1439', Rule::notIn([$request->input('on_minute') ?? -1])],
            'is_enabled' => ['required', 'boolean'],
        ]);

        // Hours already past don't count: saving never switches anything by itself.
        return [...$validated, 'handled_at' => now()];
    }

    /**
     * @param  array{id: string, name: string, online: bool, is_on: bool, watts: float|null}  $plug
     * @param  Collection<int, PlugRule>  $rules
     * @return array<string, mixed>
     */
    private function present(array $plug, ?PlugSetting $setting, Collection $rules): array
    {
        return [
            ...$plug,
            'icon' => $setting?->icon,
            'off_when_away' => $setting !== null && $setting->off_when_away,
            'away_member' => $setting?->away_member,
            'timer' => $setting?->timer_at === null ? null : ['on' => (bool) $setting->timer_on, 'at' => $setting->timer_at->toIso8601String()],
            'rules' => $rules->map($this->presentRule(...))->values()->all(),
        ];
    }

    /** @return array{id: int, weekdays: list<int>, on_minute: int|null, off_minute: int|null, is_enabled: bool} */
    private function presentRule(PlugRule $rule): array
    {
        return ['id' => $rule->id, 'weekdays' => $rule->weekdays, 'on_minute' => $rule->on_minute, 'off_minute' => $rule->off_minute, 'is_enabled' => $rule->is_enabled];
    }

    private function unlinked(): JsonResponse
    {
        return response()->json(['data' => ['is_linked' => false, 'plugs' => []]]);
    }

    private function linkKey(string $token): string
    {
        return 'plugs.link.'.hash('sha256', $token);
    }

    /** @param  Closure(): array<string, mixed>  $work */
    private function answer(Closure $work, int $status = 200): JsonResponse
    {
        try {
            return response()->json(['data' => $work()], $status);
        } catch (PlugException $exception) {
            if ($exception->failure === PlugFailure::Unreachable) {
                report($exception);
            }

            return response()->json(['message' => __('plugs.'.$exception->failure->value)], match ($exception->failure) {
                PlugFailure::Unreachable => 503,
                PlugFailure::NotLinked, PlugFailure::Offline => 409,
                PlugFailure::Unknown => 404,
                PlugFailure::BadCode => 422,
            });
        }
    }
}
