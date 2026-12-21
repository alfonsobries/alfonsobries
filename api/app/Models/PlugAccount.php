<?php

declare(strict_types=1);

namespace App\Models;

use Illuminate\Database\Eloquent\Model;

/**
 * The account the plugs belong to. Its session opens the house, so it is encrypted.
 *
 * @property string $provider
 * @property array{user_code: string, endpoint: string, uid: string, access_token: string, refresh_token: string, expires_at: int}|null $session
 */
class PlugAccount extends Model
{
    /** @var list<string> */
    protected $fillable = ['provider', 'session'];

    /** @var list<string> */
    protected $hidden = ['session'];

    /** @return array<string, string> */
    protected function casts(): array
    {
        return ['session' => 'encrypted:array'];
    }
}
