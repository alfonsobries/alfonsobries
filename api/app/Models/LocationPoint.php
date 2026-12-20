<?php

declare(strict_types=1);

namespace App\Models;

use Database\Factories\LocationPointFactory;
use Illuminate\Database\Eloquent\Factories\HasFactory;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;
use Illuminate\Support\Carbon;

/**
 * One place in someone's location history: a stop (`visit`) or a point on the
 * way (`move`). The coordinates are encrypted with the app key, so the
 * database alone never says where anyone was.
 *
 * @property string $client_id
 * @property string $kind
 * @property Carbon $recorded_at
 * @property Carbon|null $ended_at
 * @property array{latitude: float, longitude: float, accuracy: float} $position
 */
class LocationPoint extends Model
{
    /** @use HasFactory<LocationPointFactory> */
    use HasFactory;

    public const array KINDS = ['visit', 'move'];

    /**
     * @var list<string>
     */
    protected $fillable = [
        'client_id',
        'kind',
        'recorded_at',
        'ended_at',
        'position',
    ];

    /**
     * @return array<string, string>
     */
    protected function casts(): array
    {
        return [
            'recorded_at' => 'datetime',
            'ended_at' => 'datetime',
            'position' => 'encrypted:array',
        ];
    }

    /**
     * @return BelongsTo<User, $this>
     */
    public function user(): BelongsTo
    {
        return $this->belongsTo(User::class);
    }

    /**
     * @return array{id: string, kind: string, recorded_at: string, ended_at: string|null, latitude: float, longitude: float, accuracy: float}
     */
    public function toPayload(): array
    {
        return [
            'id' => $this->client_id,
            'kind' => $this->kind,
            'recorded_at' => $this->recorded_at->toIso8601String(),
            'ended_at' => $this->ended_at?->toIso8601String(),
            'latitude' => (float) $this->position['latitude'],
            'longitude' => (float) $this->position['longitude'],
            'accuracy' => (float) $this->position['accuracy'],
        ];
    }
}
