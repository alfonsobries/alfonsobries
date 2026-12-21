<?php

declare(strict_types=1);

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Support\Carbon;

/**
 * How one day of a routine went, by the calendar of who does it.
 *
 * @property string $day
 * @property int|null $start_minutes That day's start, when it was moved
 * @property bool $is_seen The morning notice was answered
 * @property Carbon|null $started_at
 * @property string|null $outcome
 * @property string|null $reason
 * @property Carbon|null $finished_at
 */
class RoutineDay extends Model
{
    public const array OUTCOMES = ['exercise', 'rest', 'draw', 'lieDown', 'cancelled', 'emergency', 'done'];

    /** @var list<string> */
    protected $fillable = ['day', 'start_minutes', 'is_seen', 'started_at', 'outcome', 'reason', 'finished_at'];

    /** @return array<string, string> */
    protected function casts(): array
    {
        return ['start_minutes' => 'integer', 'is_seen' => 'boolean', 'started_at' => 'datetime', 'finished_at' => 'datetime'];
    }

    /**
     * @return array{day: string, start_minutes: int|null, is_seen: bool, started_at: string|null, outcome: string|null, reason: string|null, finished_at: string|null}
     */
    public function toPayload(): array
    {
        return [
            'day' => $this->day,
            'start_minutes' => $this->start_minutes,
            'is_seen' => $this->is_seen,
            'started_at' => $this->started_at?->toIso8601String(),
            'outcome' => $this->outcome,
            'reason' => $this->reason,
            'finished_at' => $this->finished_at?->toIso8601String(),
        ];
    }
}
