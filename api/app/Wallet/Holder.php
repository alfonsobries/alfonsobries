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
    /** What belongs to all of them. */
    case Family = 'family';

    public function displayName(): string
    {
        return match ($this) {
            self::Andres => 'Andrés',
            self::Family => 'Familia',
            default => ucfirst($this->value),
        };
    }
}
