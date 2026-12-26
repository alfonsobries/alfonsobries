<?php

declare(strict_types=1);

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Support\Facades\Crypt;
use Illuminate\Support\Facades\Storage;
use Illuminate\Support\Str;
use RuntimeException;

/**
 * A scan of a document. It is stored encrypted and only leaves through the API.
 *
 * @property int $id
 * @property string $mime_type
 * @property string $path
 */
class WalletFile extends Model
{
    private const string DISK = 's3';

    /** @var list<string> */
    protected $fillable = ['mime_type', 'path'];

    public static function keep(WalletDocument $document, string $mimeType, string $contents): self
    {
        $path = 'wallet/'.Str::uuid7();

        if (! Storage::disk(self::DISK)->put($path, Crypt::encryptString($contents))) {
            throw new RuntimeException('The scan could not be stored.');
        }

        return $document->files()->create(['mime_type' => $mimeType, 'path' => $path]);
    }

    public function contents(): ?string
    {
        $stored = Storage::disk(self::DISK)->get($this->path);

        return $stored === null ? null : Crypt::decryptString($stored);
    }

    /** Deletes the scan from storage too. */
    public function discard(): void
    {
        $this->delete();

        if (! Storage::disk(self::DISK)->delete($this->path)) {
            report(new RuntimeException("The scan {$this->id} is gone but its file is still stored."));
        }
    }
}
