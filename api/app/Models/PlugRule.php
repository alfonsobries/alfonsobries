<?php

declare(strict_types=1);

namespace App\Models;

use Carbon\CarbonImmutable;
use Illuminate\Database\Eloquent\Model;

/**
 * Hours a plug switches at: on, off, or both as a range. A range that ends
 * before it starts ends the next day.
 *
 * @property int $id
 * @property string $plug
 * @property list<int> $weekdays 0 is Monday; the day it starts.
 * @property int|null $on_minute
 * @property int|null $off_minute
 * @property bool $is_enabled
 * @property CarbonImmutable $handled_at Everything up to here was done or doesn't count.
 */
class PlugRule extends Model
{
    /** @var list<string> */
    protected $fillable = ['plug', 'weekdays', 'on_minute', 'off_minute', 'is_enabled', 'handled_at'];

    /** @return array<string, string> */
    protected function casts(): array
    {
        return ['weekdays' => 'array', 'on_minute' => 'integer', 'off_minute' => 'integer', 'is_enabled' => 'boolean', 'handled_at' => 'immutable_datetime'];
    }

    /**
     * The last time it had to switch, up to `$now` and in the last day.
     *
     * @return array{at: CarbonImmutable, on: bool}|null
     */
    public function lastEdge(CarbonImmutable $now): ?array
    {
        $edges = [];

        foreach ($this->starts($now) as $day) {
            foreach (['on_minute' => true, 'off_minute' => false] as $field => $on) {
                if ($this->{$field} !== null) {
                    $edges[] = ['at' => $on ? $this->at($day, (int) $this->on_minute) : $this->end($day), 'on' => $on];
                }
            }
        }

        $edges = array_filter($edges, fn (array $edge): bool => $edge['at']->lte($now) && $edge['at']->gt($now->subDay()));
        usort($edges, fn (array $a, array $b): int => $a['at'] <=> $b['at']);

        return $edges === [] ? null : $edges[array_key_last($edges)];
    }

    /** Whether a range keeps the plug on at this moment. */
    public function covers(CarbonImmutable $now): bool
    {
        return $this->on_minute !== null && $this->off_minute !== null && array_any(
            $this->starts($now),
            fn (CarbonImmutable $day): bool => $this->at($day, (int) $this->on_minute)->lte($now) && $this->end($day)->gt($now),
        );
    }

    /** @return list<CarbonImmutable> */
    private function starts(CarbonImmutable $now): array
    {
        $today = $now->timezone((string) config('family.timezone'))->startOfDay();

        return array_values(array_filter(
            [$today->subDay(), $today],
            fn (CarbonImmutable $day): bool => in_array($day->dayOfWeekIso - 1, $this->weekdays, true),
        ));
    }

    private function end(CarbonImmutable $day): CarbonImmutable
    {
        $isNextDay = $this->on_minute !== null && $this->off_minute < $this->on_minute;

        return $this->at($isNextDay ? $day->addDay() : $day, (int) $this->off_minute);
    }

    private function at(CarbonImmutable $day, int $minute): CarbonImmutable
    {
        // Kept in UTC like everything in the database.
        return $day->setTime(intdiv($minute, 60), $minute % 60)->utc();
    }
}
