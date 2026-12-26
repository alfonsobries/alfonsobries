<?php

declare(strict_types=1);

namespace App\Models;

use App\Wallet\DocumentKind;
use App\Wallet\ExpiryStage;
use App\Wallet\Holder;
use Carbon\CarbonImmutable;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\HasMany;

/**
 * An official document of someone in the family. Everything it says is kept
 * encrypted, its expiry date included.
 *
 * @property int $id
 * @property DocumentKind $kind
 * @property Holder $holder
 * @property array{fields?: array<string, string>, extras?: list<array{label: string, value: string}>}|null $details
 * @property ExpiryStage|null $reminded_stage
 */
class WalletDocument extends Model
{
    /** @var list<string> */
    protected $fillable = ['kind', 'holder', 'details', 'reminded_stage'];

    /** @var list<string> */
    protected $hidden = ['details'];

    /** @return array<string, string> */
    protected function casts(): array
    {
        return ['kind' => DocumentKind::class, 'holder' => Holder::class, 'details' => 'encrypted:array', 'reminded_stage' => ExpiryStage::class];
    }

    /** @return HasMany<WalletFile, $this> */
    public function files(): HasMany
    {
        return $this->hasMany(WalletFile::class);
    }

    /** The reminder it deserves on that day, if any. */
    public function reminderOn(CarbonImmutable $today): ?ExpiryStage
    {
        $expiresOn = $this->expiresOn();
        $stage = $expiresOn === null ? null : ExpiryStage::on($today, $expiresOn);

        return $stage !== null && $this->kind->reminds($stage) ? $stage : null;
    }

    public function expiresOn(): ?CarbonImmutable
    {
        $day = $this->details['fields']['expires_on'] ?? null;

        return $day === null ? null : CarbonImmutable::parse($day, 'UTC');
    }
}
