<?php

declare(strict_types=1);

namespace App\Models;

use Carbon\CarbonImmutable;
use Illuminate\Database\Eloquent\Model;

/**
 * What the family chose for one plug, and its timer.
 *
 * @property string $plug
 * @property string|null $icon
 * @property bool $off_when_away
 * @property string|null $away_member The parent whose leaving counts; null waits for everyone to be out.
 * @property string|null $away_state Null while they are home; then "off" if leaving switched it off, or "idle".
 * @property bool|null $timer_on
 * @property CarbonImmutable|null $timer_at
 */
class PlugSetting extends Model
{
    protected $primaryKey = 'plug';

    public $incrementing = false;

    protected $keyType = 'string';

    /** @var list<string> */
    protected $fillable = ['plug', 'icon', 'off_when_away', 'away_member', 'away_state', 'timer_on', 'timer_at'];

    /** @return array<string, string> */
    protected function casts(): array
    {
        return ['off_when_away' => 'boolean', 'timer_on' => 'boolean', 'timer_at' => 'immutable_datetime'];
    }
}
