<?php

declare(strict_types=1);

namespace App\Notifications\Concerns;

trait SaysMinutes
{
    /** "15 minutos", "2 horas". */
    private function duration(int $minutes, string $locale): string
    {
        return $minutes >= 60 && $minutes % 60 === 0
            ? trans_choice('blocking.hours', intdiv($minutes, 60), ['count' => intdiv($minutes, 60)], $locale)
            : trans_choice('blocking.minutes', $minutes, ['count' => $minutes], $locale);
    }
}
