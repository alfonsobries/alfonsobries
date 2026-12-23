<?php

declare(strict_types=1);

namespace App\Savings;

use App\Models\SavingsEntry;
use App\Models\SavingsGoal;
use Carbon\CarbonImmutable;

/**
 * How the savings are going on a given day. Every calendar month from the start
 * to the due date, both included, is one instalment.
 */
final readonly class SavingsPlan
{
    public float $paid;

    /** What has to be saved: the price without what was already paid. */
    public float $target;

    public float $saved;

    public float $remaining;

    public float $savedThisMonth;

    /** Months left to save, this one included. */
    public int $monthsLeft;

    /** What this month needs. It stays put as the month's money comes in. */
    public float $monthly;

    /** What an even saving would add up to by the end of last month. */
    public float $expected;

    /** What they have saved per finished month, or null before there is one. */
    public ?float $pace;

    /** What they would have on the due date at that pace. */
    public ?float $projected;

    public bool $hasStarted;

    public function __construct(SavingsGoal $goal, public CarbonImmutable $today)
    {
        $month = $today->format('Y-m');
        $start = $goal->starts_on->format('Y-m');
        $due = $goal->due_on->format('Y-m');
        $entries = $goal->entries;
        $total = fn (callable $filter): float => round((float) $entries->filter($filter)->sum(fn (SavingsEntry $entry): float => (float) $entry->amount), 2);

        $this->hasStarted = $month >= $start;
        $this->paid = round((float) $goal->payments->sum('amount'), 2);
        $this->target = max(0, round((float) $goal->total - $this->paid, 2));
        $this->saved = $total(fn (): bool => true);
        $this->remaining = max(0, round($this->target - $this->saved, 2));
        $this->savedThisMonth = $total(fn (SavingsEntry $entry): bool => $entry->happened_on->format('Y-m') === $month);

        $isOver = $today->toDateString() > $goal->due_on->toDateString();
        $this->monthsLeft = $isOver ? 0 : self::months(max($month, $start), $due) + 1;

        $before = $this->hasStarted ? $this->saved - $this->savedThisMonth : $this->saved;
        $this->monthly = round(max(0, $this->target - $before) / max(1, $this->monthsLeft), 2);

        $instalments = self::months($start, $due) + 1;
        $finished = $this->hasStarted ? min($instalments, self::months($start, $month)) : 0;
        $this->expected = round($this->target * $finished / $instalments, 2);

        $this->pace = $finished === 0 ? null : round($total(function (SavingsEntry $entry) use ($start, $month): bool {
            $at = $entry->happened_on->format('Y-m');

            return $at >= $start && $at < $month;
        }) / $finished, 2);
        $this->projected = $this->pace === null || $this->monthsLeft === 0
            ? null
            : round($before + max($this->savedThisMonth, $this->pace) + $this->pace * ($this->monthsLeft - 1), 2);
    }

    /** The day it is where the family lives. */
    public static function today(): CarbonImmutable
    {
        return CarbonImmutable::now(config('family.timezone'));
    }

    /** @return array<string, float|int|bool|null> */
    public function toApiPayload(): array
    {
        return [
            'paid' => $this->paid,
            'target' => $this->target,
            'saved' => $this->saved,
            'remaining' => $this->remaining,
            'saved_this_month' => $this->savedThisMonth,
            'months_left' => $this->monthsLeft,
            'monthly' => $this->monthly,
            'expected' => $this->expected,
            'pace' => $this->pace,
            'projected' => $this->projected,
            'has_started' => $this->hasStarted,
        ];
    }

    private static function months(string $from, string $to): int
    {
        [$fromYear, $fromMonth] = array_map(intval(...), explode('-', $from));
        [$toYear, $toMonth] = array_map(intval(...), explode('-', $to));

        return ($toYear - $fromYear) * 12 + $toMonth - $fromMonth;
    }
}
