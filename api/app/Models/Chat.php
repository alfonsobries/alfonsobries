<?php

declare(strict_types=1);

namespace App\Models;

use Database\Factories\ChatFactory;
use Illuminate\Database\Eloquent\Factories\HasFactory;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;
use Illuminate\Database\Eloquent\Relations\HasMany;
use Illuminate\Database\Eloquent\Relations\HasOne;
use Illuminate\Database\Eloquent\SoftDeletes;
use Illuminate\Support\Str;

/**
 * One thread a person keeps with the home assistant. The main chat is where
 * messages that don't name a thread land, such as the ones from Telegram.
 */
class Chat extends Model
{
    /** @use HasFactory<ChatFactory> */
    use HasFactory;

    use SoftDeletes;

    private const PREVIEW_LENGTH = 120;

    /**
     * @var list<string>
     */
    protected $fillable = [
        'uuid',
        'user_id',
        'title',
        'is_main',
        'last_message_at',
    ];

    /**
     * @var array<string, string>
     */
    protected $casts = [
        'is_main' => 'boolean',
        'last_message_at' => 'datetime',
    ];

    protected static function booted(): void
    {
        static::creating(function (Chat $chat): void {
            $chat->uuid ??= (string) Str::uuid7();
        });
    }

    public function getRouteKeyName(): string
    {
        return 'uuid';
    }

    /**
     * @return BelongsTo<User, $this>
     */
    public function user(): BelongsTo
    {
        return $this->belongsTo(User::class);
    }

    /**
     * @return HasMany<HomeMessage, $this>
     */
    public function messages(): HasMany
    {
        return $this->hasMany(HomeMessage::class);
    }

    /**
     * @return HasOne<HomeMessage, $this>
     */
    public function firstMessage(): HasOne
    {
        return $this->hasOne(HomeMessage::class)->oldestOfMany();
    }

    /**
     * @return HasOne<HomeMessage, $this>
     */
    public function lastMessage(): HasOne
    {
        return $this->hasOne(HomeMessage::class)->latestOfMany();
    }

    public static function mainFor(User $user): self
    {
        return self::query()->firstOrCreate(
            ['user_id' => $user->id, 'is_main' => true],
            ['title' => __('home.main_chat_title', [], 'es')],
        );
    }

    /**
     * @return array{id: string, title: string|null, is_main: bool, preview: string|null, last_message_at: string|null}
     */
    public function toApiPayload(): array
    {
        return [
            'id' => $this->uuid,
            'title' => $this->title ?? $this->excerpt($this->firstMessage, 60),
            'is_main' => $this->is_main,
            'preview' => $this->excerpt($this->lastMessage, self::PREVIEW_LENGTH),
            'last_message_at' => ($this->last_message_at ?? $this->created_at)?->toIso8601String(),
        ];
    }

    private function excerpt(?HomeMessage $message, int $length): ?string
    {
        $text = Str::squish($this->withoutMarkdown($message?->spokenText() ?? ''));

        return $text === '' ? null : Str::limit($text, $length);
    }

    private function withoutMarkdown(string $text): string
    {
        return (string) preg_replace(
            ['/```.*?(```|$)/s', '/^\s*\|.*$/m', '/!?\[([^\]]*)\]\([^)]*\)/', '/^\s{0,3}(#{1,6}|>|[-*+])\s+/m', '/\*\*|__|`/'],
            [' ', ' ', '$1', '', ''],
            $text,
        );
    }
}
