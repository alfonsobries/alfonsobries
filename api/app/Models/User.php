<?php

namespace App\Models;

// use Illuminate\Contracts\Auth\MustVerifyEmail;
use App\Climate\Presence;
use Database\Factories\UserFactory;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Database\Eloquent\Factories\HasFactory;
use Illuminate\Database\Eloquent\Relations\HasMany;
use Illuminate\Foundation\Auth\User as Authenticatable;
use Illuminate\Notifications\Notifiable;
use Illuminate\Support\Collection;
use Laravel\Sanctum\HasApiTokens;

class User extends Authenticatable
{
    /** @use HasFactory<UserFactory> */
    use HasApiTokens, HasFactory, Notifiable;

    /**
     * The attributes that are mass assignable.
     *
     * @var list<string>
     */
    protected $fillable = [
        'name',
        'email',
        'password',
        'apple_id',
        'family_member',
        'telegram_chat_id',
        'telegram_username',
    ];

    /**
     * The attributes that should be hidden for serialization.
     *
     * @var list<string>
     */
    protected $hidden = [
        'password',
        'remember_token',
        'apple_id',
        'telegram_chat_id',
    ];

    /**
     * The attributes that should be cast.
     *
     * @var array<string, string>
     */
    protected $casts = [
        'email_verified_at' => 'datetime',
        'telegram_chat_id' => 'integer',
        'presence' => Presence::class,
        'presence_changed_at' => 'datetime',
        'presence_reported_at' => 'datetime',
    ];

    /**
     * The two people who use the app.
     *
     * @var list<string>
     */
    public const PARENTS = ['alfonso', 'saida'];

    /**
     * Which family member an Apple sign-in identity maps to, so a login can be
     * tied to the right seeded person. Null for anyone who isn't family.
     */
    public static function familyMemberForAppleId(?string $appleId): ?string
    {
        if ($appleId === null) {
            return null;
        }

        return match ($appleId) {
            config('site.family.alfonso_apple_id') => 'alfonso',
            config('site.family.saida_apple_id') => 'saida',
            default => null,
        };
    }

    /**
     * Limit the query to the people who represent a family member.
     *
     * @param  Builder<User>  $query
     */
    public function scopeFamily($query): void
    {
        $query->whereNotNull('family_member');
    }

    public function isParent(): bool
    {
        return in_array($this->family_member, self::PARENTS, true);
    }

    /** The other parent, who answers this one's requests. */
    public function partner(): ?self
    {
        if (! $this->isParent()) {
            return null;
        }

        return self::query()->whereIn('family_member', self::PARENTS)->whereKeyNot($this->getKey())->first();
    }

    public function firstName(): string
    {
        return (string) strtok((string) $this->name, ' ');
    }

    public function isAlfonso(): bool
    {
        return $this->family_member === 'alfonso';
    }

    public function isSaida(): bool
    {
        return $this->family_member === 'saida';
    }

    public function isFamilyMember(): bool
    {
        return $this->family_member !== null;
    }

    /**
     * @return HasMany<HomeMessage, $this>
     */
    public function homeMessages(): HasMany
    {
        return $this->hasMany(HomeMessage::class);
    }

    /**
     * @return HasMany<Chat, $this>
     */
    public function chats(): HasMany
    {
        return $this->hasMany(Chat::class);
    }

    /**
     * @return HasMany<LocationPoint, $this>
     */
    public function locationPoints(): HasMany
    {
        return $this->hasMany(LocationPoint::class);
    }

    /**
     * @return HasMany<DeviceToken, $this>
     */
    public function deviceTokens(): HasMany
    {
        return $this->hasMany(DeviceToken::class);
    }

    /**
     * The iPhones to deliver notifications to.
     *
     * @return Collection<int, DeviceToken>
     */
    public function routeNotificationForApns(): Collection
    {
        return $this->deviceTokens->whereNotNull('apns_token')->values();
    }
}
