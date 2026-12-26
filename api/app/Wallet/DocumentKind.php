<?php

declare(strict_types=1);

namespace App\Wallet;

enum DocumentKind: string
{
    case Passport = 'passport';
    case Visa = 'visa';
    case VoterCard = 'ine';
    case License = 'license';

    /**
     * What each document says, as the forms that ask for it call it.
     *
     * @return list<string>
     */
    public function fields(): array
    {
        return match ($this) {
            self::Passport => ['number', 'expires_on', 'issued_on', 'name', 'birth_date', 'birth_place', 'nationality', 'curp', 'authority'],
            self::Visa => ['number', 'expires_on', 'issued_on', 'control_number', 'class', 'name', 'birth_date', 'issuing_post'],
            self::VoterCard => ['elector_key', 'expires_on', 'curp', 'cic', 'ocr', 'section', 'name', 'birth_date', 'address'],
            self::License => ['number', 'expires_on', 'issued_on', 'class', 'name', 'birth_date', 'authority'],
        };
    }

    public static function isDate(string $field): bool
    {
        return in_array($field, ['expires_on', 'issued_on', 'birth_date'], true);
    }
}
