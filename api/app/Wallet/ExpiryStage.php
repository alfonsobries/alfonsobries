<?php

declare(strict_types=1);

namespace App\Wallet;

use Carbon\CarbonImmutable;

/** How close a document is to expiring. Each stage is worth one reminder. */
enum ExpiryStage: string
{
    case Year = 'year';
    case HalfYear = 'half_year';
    case Quarter = 'quarter';
    case Month = 'month';
    case TwoWeeks = 'two_weeks';
    case Week = 'week';
    case LastDay = 'last_day';
    case Expired = 'expired';

    /** Null while there is more than a year left. A document is still valid on the day it expires. */
    public static function on(CarbonImmutable $today, CarbonImmutable $expiresOn): ?self
    {
        return match (true) {
            $today > $expiresOn => self::Expired,
            $today >= $expiresOn->subDay() => self::LastDay,
            $today >= $expiresOn->subWeek() => self::Week,
            $today >= $expiresOn->subWeeks(2) => self::TwoWeeks,
            $today >= $expiresOn->subMonthNoOverflow() => self::Month,
            $today >= $expiresOn->subMonthsNoOverflow(3) => self::Quarter,
            $today >= $expiresOn->subMonthsNoOverflow(6) => self::HalfYear,
            $today >= $expiresOn->subYearNoOverflow() => self::Year,
            default => null,
        };
    }

    public function isUrgent(): bool
    {
        return ! in_array($this, [self::Year, self::HalfYear], true);
    }
}
