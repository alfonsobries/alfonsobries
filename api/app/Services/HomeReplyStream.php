<?php

declare(strict_types=1);

namespace App\Services;

use App\Events\HomeMessageStreamed;
use App\Models\HomeMessage;
use Illuminate\Support\Facades\Cache;
use Laravel\Ai\Streaming\Events\Error;
use Laravel\Ai\Streaming\Events\ProviderToolEvent;
use Laravel\Ai\Streaming\Events\StreamEvent;
use Laravel\Ai\Streaming\Events\TextDelta;
use Laravel\Ai\Streaming\Events\ToolCall;
use RuntimeException;
use Throwable;

/**
 * Follows an answer as the model writes it: sends each piece to the person's
 * open screens, keeps the text saved so a screen that opens midway catches up,
 * and cuts it short when they ask it to stop.
 */
class HomeReplyStream
{
    /** How often pieces go out; faster than this the eye can't tell. */
    private const BROADCAST_EVERY = 0.08;

    private const SAVE_EVERY = 1.0;

    private string $text = '';

    private string $unsent = '';

    private float $lastBroadcast = 0;

    private float $lastSave = 0;

    private bool $reachable = true;

    public function __construct(private readonly HomeMessage $reply) {}

    public static function stop(HomeMessage $reply): void
    {
        Cache::put(self::stopKey($reply), true, now()->addMinutes(10));
    }

    /**
     * @param  iterable<StreamEvent>  $events
     */
    public function consume(iterable $events): string
    {
        Cache::forget(self::stopKey($this->reply));

        $step = null;

        foreach ($events as $event) {
            if ($event instanceof Error && ! $event->recoverable) {
                throw new RuntimeException($event->message);
            }

            if ($event instanceof TextDelta) {
                // Each step of the answer is its own message; without a break
                // the text before and after a tool runs together.
                $separator = $step !== null && $step !== $event->messageId && $this->text !== '' ? "\n\n" : '';
                $step = $event->messageId;
                $this->append($separator.$event->delta);
            } elseif ($event instanceof ToolCall) {
                $this->broadcast($event->toolCall->name);
            } elseif ($event instanceof ProviderToolEvent) {
                $this->broadcast('web_search');
            }

            if (Cache::pull(self::stopKey($this->reply))) {
                break;
            }
        }

        $this->broadcast();

        return $this->text;
    }

    private function append(string $delta): void
    {
        $this->text .= $delta;
        $this->unsent .= $delta;
        $now = microtime(true);

        if ($now - $this->lastBroadcast >= self::BROADCAST_EVERY) {
            $this->broadcast();
        }

        if ($now - $this->lastSave >= self::SAVE_EVERY) {
            $this->lastSave = $now;
            $this->reply->update(['content' => $this->text]);
        }
    }

    private function broadcast(?string $activity = null): void
    {
        if (! $this->reachable || ($this->unsent === '' && $activity === null)) {
            return;
        }

        $sent = substr($this->text, 0, strlen($this->text) - strlen($this->unsent));

        try {
            HomeMessageStreamed::dispatch($this->reply, self::utf16Length($sent), $this->unsent, $activity);
        } catch (Throwable $exception) {
            // The answer is saved either way and screens fall back to asking
            // for it; retrying a dead socket on every piece would stall it.
            $this->reachable = false;
            report($exception);
        }

        $this->unsent = '';
        $this->lastBroadcast = microtime(true);
    }

    private static function utf16Length(string $text): int
    {
        return intdiv(strlen((string) mb_convert_encoding($text, 'UTF-16LE', 'UTF-8')), 2);
    }

    private static function stopKey(HomeMessage $reply): string
    {
        return "home-reply:{$reply->id}:stop";
    }
}
