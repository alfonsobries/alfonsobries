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
            self::Visa => ['number', 'expires_on', 'issued_on', 'issuing_post', 'class', 'entries', 'control_number', 'passport_number', 'name', 'birth_date', 'nationality', 'annotation'],
            self::VoterCard => ['elector_key', 'expires_on', 'curp', 'cic', 'ocr', 'section', 'name', 'birth_date', 'address'],
            self::License => ['number', 'expires_on', 'issued_on', 'class', 'name', 'birth_date', 'authority'],
        };
    }

    /**
     * Passports and visas take months to renew, so they are worth every reminder. A voter card
     * only needs the last ones, and a license none.
     */
    public function reminds(ExpiryStage $stage): bool
    {
        return match ($this) {
            self::Passport, self::Visa => true,
            self::VoterCard => $stage->isUrgent(),
            self::License => false,
        };
    }

    public static function isDate(string $field): bool
    {
        return in_array($field, ['expires_on', 'issued_on', 'birth_date'], true);
    }
}
