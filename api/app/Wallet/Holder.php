<?php

declare(strict_types=1);

namespace App\Wallet;

/** Whose document it is. */
enum Holder: string
{
    case Alfonso = 'alfonso';
    case Saida = 'saida';
    case Regina = 'regina';
    case Andres = 'andres';

    public function displayName(): string
    {
        return $this === self::Andres ? 'Andrés' : ucfirst($this->value);
    }
}
