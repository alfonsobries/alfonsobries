<?php

declare(strict_types=1);

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\HasMany;

/**
 * Something a parent does at a set time that pauses their devices, like the
 * gym. The settings carry personal texts, so they are encrypted.
 *
 * @property int $user_id
 * @property string $name
 * @property array<string, mixed>|null $settings
 */
class Routine extends Model
{
    /** @var list<string> */
    protected $fillable = ['user_id', 'name', 'settings'];

    /** @return array<string, string> */
    protected function casts(): array
    {
        return ['settings' => 'encrypted:array'];
    }

    /** @return HasMany<RoutineDay, $this> */
    public function days(): HasMany
    {
        return $this->hasMany(RoutineDay::class);
    }
}
