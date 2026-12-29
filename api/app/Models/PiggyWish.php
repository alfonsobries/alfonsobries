<?php

declare(strict_types=1);

namespace App\Models;

use App\Piggy\Child;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\HasOne;
use Illuminate\Support\Facades\Storage;
use Illuminate\Support\Str;
use RuntimeException;

/**
 * Something a child wants to buy. It is bought once a movement paid for it.
 *
 * @property int $id
 * @property Child $child
 * @property string $name
 * @property string $emoji
 * @property int $price
 * @property bool $is_main
 * @property string|null $picture Where its picture is stored
 * @property-read PiggyEntry|null $purchase
 */
class PiggyWish extends Model
{
    private const string DISK = 's3';

    /** @var list<string> */
    protected $fillable = ['child', 'name', 'emoji', 'price', 'is_main', 'picture'];

    /** @return array<string, string> */
    protected function casts(): array
    {
        return ['child' => Child::class, 'price' => 'integer', 'is_main' => 'boolean'];
    }

    /** @return HasOne<PiggyEntry, $this> */
    public function purchase(): HasOne
    {
        return $this->hasOne(PiggyEntry::class);
    }

    public function keepPicture(string $contents): void
    {
        $path = 'piggy/'.Str::uuid7().'.png';

        if (! Storage::disk(self::DISK)->put($path, $contents)) {
            throw new RuntimeException('The picture could not be stored.');
        }

        $previous = $this->picture;
        $this->update(['picture' => $path]);
        self::discard($previous);
    }

    public function pictureContents(): ?string
    {
        return $this->picture === null ? null : Storage::disk(self::DISK)->get($this->picture);
    }

    public function discardPicture(): void
    {
        self::discard($this->picture);
    }

    private static function discard(?string $path): void
    {
        if ($path !== null && ! Storage::disk(self::DISK)->delete($path)) {
            report(new RuntimeException("The picture {$path} is not used anymore but is still stored."));
        }
    }
}
