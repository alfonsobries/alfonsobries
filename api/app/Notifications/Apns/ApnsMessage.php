<?php

declare(strict_types=1);

namespace App\Notifications\Apns;

/**
 * A push as Apple's service takes it. `url` is what tapping it opens.
 */
final readonly class ApnsMessage
{
    public function __construct(
        public string $title,
        public string $body,
        public ?string $url = null,
        public ?string $threadId = null,
    ) {}

    /**
     * @return array<string, mixed>
     */
    public function toPayload(): array
    {
        return [
            'aps' => array_filter([
                'alert' => ['title' => $this->title, 'body' => $this->body],
                'sound' => 'default',
                'thread-id' => $this->threadId,
            ]),
            ...($this->url === null ? [] : ['url' => $this->url]),
        ];
    }
}
