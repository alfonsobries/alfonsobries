<?php

declare(strict_types=1);

namespace App\Plugs;

use App\Climate\ClimateAutomation;
use App\Models\PlugRule;
use App\Models\PlugSetting;
use App\Models\User;
use App\Notifications\PlugMissedNotification;
use Carbon\CarbonImmutable;
use Illuminate\Support\Collection;

/**
 * Switches the plugs at their hours, when their timer ends, and when nobody is
 * home. Each change is made once, so a plug switched by hand stays that way
 * until the next one. One that can't be reached is tried again every minute.
 */
class PlugAutomation
{
    /** How long a change is tried before giving up and telling the parents. */
    public const int PATIENCE_MINUTES = 30;

    public function __construct(private readonly Plugs $plugs, private readonly ClimateAutomation $presence) {}

    public function run(): void
    {
        if (! $this->plugs->isLinked()) {
            return;
        }

        $now = CarbonImmutable::now();
        $this->followRules($now);
        $this->endTimers($now);
        $this->followPresence();
    }

    private function followRules(CarbonImmutable $now): void
    {
        $rules = PlugRule::query()->where('is_enabled', true)->orderBy('id')->get();
        /** @var Collection<int, array{rule: PlugRule, at: CarbonImmutable, on: bool}> $due */
        $due = $rules->map(function (PlugRule $rule) use ($now): ?array {
            $edge = $rule->lastEdge($now);

            return $edge !== null && $edge['at']->gt($rule->handled_at) ? ['rule' => $rule, ...$edge] : null;
        })->filter();

        // The latest change of each plug is the one that counts; on wins a tie.
        foreach ($due->groupBy(fn (array $edge): string => $edge['rule']->plug) as $plug => $edges) {
            $edge = $edges->sortBy(fn (array $edge): array => [$edge['at']->getTimestamp(), $edge['on']])->last();
            $isKeptOn = ! $edge['on'] && $rules->contains(fn (PlugRule $rule): bool => $rule->plug === $plug && $rule->covers($now));

            if ($isKeptOn || $this->attempt((string) $plug, $edge['on'], $edge['at'], $now)) {
                $edges->each(fn (array $edge) => $edge['rule']->update(['handled_at' => $edge['at']]));
            }
        }
    }

    private function endTimers(CarbonImmutable $now): void
    {
        foreach (PlugSetting::query()->where('timer_at', '<=', $now)->get() as $setting) {
            $at = $setting->timer_at;

            if ($at !== null && $this->attempt($setting->plug, (bool) $setting->timer_on, $at, $now)) {
                // Somebody may have set another one meanwhile.
                PlugSetting::query()->whereKey($setting->plug)->where('timer_at', $at)->update(['timer_at' => null, 'timer_on' => null]);
            }
        }
    }

    private function followPresence(): void
    {
        $settings = PlugSetting::query()->where('off_when_away', true)->get();
        $isEmpty = $settings->isNotEmpty() && $this->presence->isHouseEmpty();
        $pending = $settings->filter(fn (PlugSetting $setting): bool => $isEmpty ? $setting->away_state === null : $setting->away_state !== null);

        if ($pending->isEmpty() || (! $isEmpty && $this->presence->everyoneAway())) {
            return;
        }

        $isOn = $isEmpty ? array_column($this->plugs->all(), 'is_on', 'id') : [];

        foreach ($pending as $setting) {
            try {
                if ($isEmpty) {
                    $wasOn = $isOn[$setting->plug] ?? false;

                    if ($wasOn) {
                        $this->plugs->switch($setting->plug, false);
                    }

                    $setting->update(['away_state' => $wasOn ? 'off' : 'idle']);

                    continue;
                }

                if ($setting->away_state === 'off') {
                    $this->plugs->switch($setting->plug, true);
                }

                $setting->update(['away_state' => null]);
            } catch (PlugException $exception) {
                $this->reportUnlessOffline($exception);
            }
        }
    }

    /** Whether the change is settled: made, or given up on. */
    private function attempt(string $plug, bool $on, CarbonImmutable $at, CarbonImmutable $now): bool
    {
        $isLate = $at->lte($now->subMinutes(self::PATIENCE_MINUTES));

        try {
            if (! $isLate) {
                $this->plugs->switch($plug, $on);
            }
        } catch (PlugException $exception) {
            // One taken out of Smart Life has nothing left to switch.
            if ($exception->failure === PlugFailure::Unknown) {
                return true;
            }

            $this->reportUnlessOffline($exception);

            return false;
        }

        if ($isLate) {
            $this->tell($plug, $on);
        }

        return true;
    }

    private function tell(string $plug, bool $on): void
    {
        try {
            $name = $this->plugs->find($plug)['name'];
        } catch (PlugException) {
            $name = null;
        }

        User::query()->whereIn('family_member', User::PARENTS)->get()->each(fn (User $parent) => $parent->notify(new PlugMissedNotification($name, $on)));
    }

    private function reportUnlessOffline(PlugException $exception): void
    {
        if ($exception->failure === PlugFailure::NotLinked) {
            throw $exception;
        }

        if ($exception->failure !== PlugFailure::Offline) {
            report($exception);
        }
    }
}
