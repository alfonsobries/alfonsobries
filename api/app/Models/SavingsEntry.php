<?php

declare(strict_types=1);

namespace App\Models;

use Carbon\CarbonImmutable;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

/**
 * Money that went into an account, or out of it when the amount is negative.
 *
 * @property int $id
 * @property int $savings_account_id
 * @property int|null $user_id Who recorded it
 * @property string $amount
 * @property string|null $note
 * @property CarbonImmutable $happened_on
 * @property-read SavingsAccount $account
 */
class SavingsEntry extends Model
{
    /** @var list<string> */
    protected $fillable = ['savings_account_id', 'user_id', 'amount', 'note', 'happened_on'];

    /** @return array<string, string> */
    protected function casts(): array
    {
        return ['amount' => 'decimal:2', 'happened_on' => 'immutable_date'];
    }

    /** @return BelongsTo<SavingsAccount, $this> */
    public function account(): BelongsTo
    {
        return $this->belongsTo(SavingsAccount::class, 'savings_account_id');
    }
}
