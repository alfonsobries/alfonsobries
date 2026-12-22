<?php

declare(strict_types=1);

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

/**
 * What a parent's computers block, the same on each of them. The server keeps it
 * encrypted and never reads it: only its owner's devices know what it says.
 *
 * @property int $user_id
 * @property int $version
 * @property string|null $plan
 */
class BlockPlan extends Model
{
    /** @var list<string> */
    protected $fillable = ['user_id', 'version', 'plan'];

    /** @var array<string, int> */
    protected $attributes = ['version' => 0];

    /** @var list<string> */
    protected $hidden = ['plan'];

    /** @return array<string, string> */
    protected function casts(): array
    {
        return ['version' => 'integer', 'plan' => 'encrypted'];
    }

    /** @return BelongsTo<User, $this> */
    public function user(): BelongsTo
    {
        return $this->belongsTo(User::class);
    }
}
