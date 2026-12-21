<?php

declare(strict_types=1);

namespace App\Plugs;

use RuntimeException;
use Throwable;

class PlugException extends RuntimeException
{
    public function __construct(string $message, public readonly PlugFailure $failure = PlugFailure::Unreachable, ?Throwable $previous = null)
    {
        parent::__construct($message, 0, $previous);
    }
}
