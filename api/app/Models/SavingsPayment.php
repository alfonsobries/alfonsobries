<?php

declare(strict_types=1);

namespace App\Models;

use Carbon\CarbonImmutable;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\HasMany;

/**
 * A part of the price already handed over, with its receipts.
 *
 * @property int $id
 * @property string $name
 * @property string $amount
 * @property string|null $method
 * @property CarbonImmutable $paid_on
 */
class SavingsPayment extends Model
{
    /** @var list<string> */
    protected $fillable = ['name', 'amount', 'method', 'paid_on'];

    /** @return array<string, string> */
    protected function casts(): array
    {
        return ['amount' => 'decimal:2', 'paid_on' => 'immutable_date'];
    }

    /** @return HasMany<SavingsDocument, $this> */
    public function documents(): HasMany
    {
        return $this->hasMany(SavingsDocument::class);
    }
}
