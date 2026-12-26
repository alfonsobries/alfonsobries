<?php

declare(strict_types=1);

namespace App\Wallet;

enum DocumentKind: string
{
    case Passport = 'passport';
    case Visa = 'visa';
    case VoterCard = 'ine';
    case PopulationKey = 'curp';
    case BirthCertificate = 'birth';
    case License = 'license';
    case MarriageCertificate = 'marriage';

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
            self::PopulationKey => ['curp', 'name', 'birth_date', 'registered_in'],
            self::BirthCertificate => ['act_number', 'electronic_id', 'curp', 'name', 'birth_date', 'birth_place', 'registered_on', 'registered_in', 'municipality', 'registry_office', 'book'],
            self::MarriageCertificate => ['act_number', 'electronic_id', 'spouses', 'regime', 'registered_on', 'registered_in', 'municipality', 'registry_office', 'book'],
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
            self::PopulationKey, self::BirthCertificate, self::License, self::MarriageCertificate => false,
        };
    }

    /** The family shares one marriage certificate; the rest belong to someone. */
    public function canBelongTo(Holder $holder): bool
    {
        return ($this === self::MarriageCertificate) === ($holder === Holder::Family);
    }

    /** The app refuses the whole list when it has a kind it does not know, until this build. */
    public function isKnownTo(int $appBuild): bool
    {
        return $appBuild >= 125 || in_array($this, [self::Passport, self::Visa, self::VoterCard, self::License], true);
    }

    public static function isDate(string $field): bool
    {
        return in_array($field, ['expires_on', 'issued_on', 'birth_date', 'registered_on'], true);
    }
}
