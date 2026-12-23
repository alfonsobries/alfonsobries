<?php

declare(strict_types=1);

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;
use Illuminate\Database\Eloquent\Relations\HasMany;

/**
 * Where part of the savings sits. `owner` is a family member, or null when it
 * belongs to both.
 *
 * @property int $id
 * @property int $savings_goal_id
 * @property string $name
 * @property string|null $owner
 */
class SavingsAccount extends Model
{
    /** @var list<string> */
    protected $fillable = ['name', 'owner'];

    /** @return BelongsTo<SavingsGoal, $this> */
    public function goal(): BelongsTo
    {
        return $this->belongsTo(SavingsGoal::class, 'savings_goal_id');
    }

    /** @return HasMany<SavingsEntry, $this> */
    public function entries(): HasMany
    {
        return $this->hasMany(SavingsEntry::class);
    }
}
