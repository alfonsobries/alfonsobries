<?php

declare(strict_types=1);

namespace App\Models;

use Database\Factories\UnlockRequestFactory;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Database\Eloquent\Factories\HasFactory;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;
use Illuminate\Support\Carbon;

/**
 * One parent asking the other for a few minutes on an app their phone
 * blocks. Which app it is stays on the asking phone; only its name travels.
 *
 * @property int $requester_id
 * @property int $approver_id
 * @property string $group_name
 * @property string|null $app_name
 * @property int|null $minutes The time asked for
 * @property string|null $message What the asking parent wrote
 * @property string $status
 * @property Carbon|null $until
 * @property Carbon|null $answered_at
 * @property Carbon $expires_at
 * @property Carbon $created_at
 * @property-read User $requester
 * @property-read User $approver
 */
class UnlockRequest extends Model
{
    /** @use HasFactory<UnlockRequestFactory> */
    use HasFactory;

    public const string PENDING = 'pending';

    public const string APPROVED = 'approved';

    public const string DENIED = 'denied';

    /** How long a request waits for an answer. */
    public const int MINUTES_TO_ANSWER = 120;

    /**
     * @var list<string>
     */
    protected $fillable = [
        'requester_id',
        'approver_id',
        'group_name',
        'app_name',
        'minutes',
        'message',
        'status',
        'until',
        'answered_at',
        'expires_at',
    ];

    /**
     * @return array<string, string>
     */
    protected function casts(): array
    {
        return [
            'minutes' => 'integer',
            'until' => 'datetime',
            'answered_at' => 'datetime',
            'expires_at' => 'datetime',
        ];
    }

    /**
     * @return BelongsTo<User, $this>
     */
    public function requester(): BelongsTo
    {
        return $this->belongsTo(User::class, 'requester_id');
    }

    /**
     * @return BelongsTo<User, $this>
     */
    public function approver(): BelongsTo
    {
        return $this->belongsTo(User::class, 'approver_id');
    }

    /**
     * @param  Builder<UnlockRequest>  $query
     */
    public function scopeWaiting(Builder $query): void
    {
        $query->where('status', self::PENDING)->where('expires_at', '>', now());
    }

    public function isWaiting(): bool
    {
        return $this->status === self::PENDING && $this->expires_at->isFuture();
    }

    /** What the asked app is called, or its group when the phone couldn't tell. */
    public function subject(): string
    {
        return $this->app_name ?? $this->group_name;
    }

    /**
     * @return array{id: int, group: string, app: string|null, minutes: int|null, message: string|null, status: string, requester: string, until: string|null, expires_at: string, created_at: string}
     */
    public function toPayload(): array
    {
        return [
            'id' => $this->id,
            'group' => $this->group_name,
            'app' => $this->app_name,
            'minutes' => $this->minutes,
            'message' => $this->message,
            'status' => $this->status === self::PENDING && ! $this->expires_at->isFuture() ? 'expired' : $this->status,
            'requester' => $this->requester->firstName(),
            'until' => $this->until?->toIso8601String(),
            'expires_at' => $this->expires_at->toIso8601String(),
            'created_at' => $this->created_at->toIso8601String(),
        ];
    }
}
