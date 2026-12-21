<?php

declare(strict_types=1);

namespace App\Notifications\Apns;

/**
 * A push as Apple's service takes it. `url` is what tapping it opens.
 */
final readonly class ApnsMessage
{
    public function __construct(
        public ?string $title,
        public ?string $body,
        public ?string $url = null,
        public ?string $threadId = null,
        /** Also wakes the app in the background, when the system allows it. */
        public bool $wakesApp = false,
    ) {}

    /** Only wakes the app; nobody sees it. */
    public static function silent(): self
    {
        return new self(title: null, body: null, wakesApp: true);
    }

    public function isSilent(): bool
    {
        return $this->title === null;
    }

    /**
     * @return array<string, mixed>
     */
    public function toPayload(): array
    {
        return [
            'aps' => array_filter([
                'alert' => $this->isSilent() ? null : ['title' => $this->title, 'body' => $this->body],
                'sound' => $this->isSilent() ? null : 'default',
                'thread-id' => $this->threadId,
                'content-available' => $this->wakesApp ? 1 : null,
            ]),
            ...($this->url === null ? [] : ['url' => $this->url]),
        ];
    }
}
