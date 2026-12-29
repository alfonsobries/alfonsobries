<?php

declare(strict_types=1);

namespace App\Piggy;

/** Whose piggy bank it is. */
enum Child: string
{
    case Regina = 'regina';
    case Andres = 'andres';

    public function displayName(): string
    {
        return $this === self::Andres ? 'Andrés' : ucfirst($this->value);
    }
}
