<?php

declare(strict_types=1);

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Support\Facades\Crypt;
use Illuminate\Support\Facades\Storage;
use Illuminate\Support\Str;

/**
 * A receipt or a contract. The files carry tax ids and bank details, so they
 * are stored encrypted and only leave through the API.
 *
 * @property int $id
 * @property int|null $savings_payment_id
 * @property string $name
 * @property string $mime_type
 * @property string $path
 */
class SavingsDocument extends Model
{
    private const string DISK = 's3';

    /** @var list<string> */
    protected $fillable = ['savings_payment_id', 'name', 'mime_type', 'path'];

    public static function keep(SavingsGoal $goal, ?SavingsPayment $payment, string $name, string $mimeType, string $contents): self
    {
        $path = 'savings/'.Str::uuid7();

        if (! Storage::disk(self::DISK)->put($path, Crypt::encryptString($contents))) {
            throw new \RuntimeException('The document could not be stored.');
        }

        return $goal->documents()->create(['savings_payment_id' => $payment?->id, 'name' => $name, 'mime_type' => $mimeType, 'path' => $path]);
    }

    public function contents(): ?string
    {
        $stored = Storage::disk(self::DISK)->get($this->path);

        return $stored === null ? null : Crypt::decryptString($stored);
    }
}
