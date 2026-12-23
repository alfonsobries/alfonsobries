<?php

declare(strict_types=1);

namespace App\Models;

use Carbon\CarbonImmutable;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\HasMany;
use Illuminate\Database\Eloquent\Relations\HasManyThrough;

/**
 * What the couple is buying: its price, what they already paid of it and what
 * they put aside for the rest.
 *
 * @property int $id
 * @property string $name
 * @property string $total
 * @property CarbonImmutable $starts_on
 * @property CarbonImmutable $due_on
 */
class SavingsGoal extends Model
{
    /** @var list<string> */
    protected $fillable = ['name', 'total', 'starts_on', 'due_on'];

    /** @return array<string, string> */
    protected function casts(): array
    {
        return ['total' => 'decimal:2', 'starts_on' => 'immutable_date', 'due_on' => 'immutable_date'];
    }

    /** @return HasMany<SavingsAccount, $this> */
    public function accounts(): HasMany
    {
        return $this->hasMany(SavingsAccount::class);
    }

    /** @return HasManyThrough<SavingsEntry, SavingsAccount, $this> */
    public function entries(): HasManyThrough
    {
        return $this->hasManyThrough(SavingsEntry::class, SavingsAccount::class);
    }

    /** @return HasMany<SavingsPayment, $this> */
    public function payments(): HasMany
    {
        return $this->hasMany(SavingsPayment::class);
    }

    /** @return HasMany<SavingsDocument, $this> */
    public function documents(): HasMany
    {
        return $this->hasMany(SavingsDocument::class);
    }
}
