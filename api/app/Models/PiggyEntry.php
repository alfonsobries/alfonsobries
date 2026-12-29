<?php

declare(strict_types=1);

namespace App\Models;

use App\Piggy\Child;
use App\Piggy\Place;
use Carbon\CarbonImmutable;
use Illuminate\Database\Eloquent\Model;

/**
 * Money that went into a child's piggy bank, or out of it when the amount is
 * negative.
 *
 * @property int $id
 * @property string $key
 * @property Child $child
 * @property int|null $user_id Who recorded it
 * @property int|null $piggy_wish_id
 * @property int $amount
 * @property Place $place
 * @property string $emoji
 * @property string|null $note
 * @property CarbonImmutable $happened_on
 */
class PiggyEntry extends Model
{
    /** @var list<string> */
    protected $fillable = ['key', 'child', 'user_id', 'piggy_wish_id', 'amount', 'place', 'emoji', 'note', 'happened_on'];

    /** @return array<string, string> */
    protected function casts(): array
    {
        return ['child' => Child::class, 'amount' => 'integer', 'place' => Place::class, 'happened_on' => 'immutable_date'];
    }
}
