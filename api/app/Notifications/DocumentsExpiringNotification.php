<?php

declare(strict_types=1);

namespace App\Notifications;

use App\Models\WalletDocument;
use App\Notifications\Apns\ApnsChannel;
use App\Notifications\Apns\ApnsMessage;
use App\Wallet\ExpiryStage;
use Carbon\CarbonImmutable;
use Illuminate\Notifications\Notification;
use Illuminate\Support\Collection;

/** Tells a parent which documents expire soon. It never says their numbers. */
class DocumentsExpiringNotification extends Notification
{
    /** The language the household reads notifications in. */
    private const string LOCALE = 'es';

    /** Under this many days, "a month" says too little. */
    private const int DAYS_WORTH_COUNTING = 45;

    /** @param Collection<int, WalletDocument> $documents Each with an expiry date, the closest first. */
    public function __construct(public readonly Collection $documents, public readonly CarbonImmutable $today) {}

    /** @return array<int, class-string> */
    public function via(object $notifiable): array
    {
        return [ApnsChannel::class];
    }

    public function toApns(object $notifiable): ApnsMessage
    {
        [$title, $body] = $this->documents->count() === 1 ? $this->one($this->documents->firstOrFail()) : $this->several();

        return new ApnsMessage(title: $title, body: $body, url: config('site.app_scheme').'://wallet', threadId: 'wallet');
    }

    /** @return array{string, string} */
    private function one(WalletDocument $document): array
    {
        $expiresOn = $this->expiresOn($document);
        $stage = ExpiryStage::on($this->today, $expiresOn);
        $hint = match (true) {
            $stage === ExpiryStage::Expired => 'expired',
            $stage?->isUrgent() === true => 'urgent',
            $stage === ExpiryStage::HalfYear => $document->kind->value === 'passport' ? 'half_year_passport' : 'half_year',
            default => 'year',
        };

        return [
            $this->urgent($stage?->isUrgent() === true && $stage !== ExpiryStage::Expired, $this->say("the.{$document->kind->value}", ['name' => $document->holder->displayName()]).' '.$this->when($expiresOn)),
            $this->say("hint.{$hint}", ['date' => $expiresOn->locale(self::LOCALE)->isoFormat('D [de] MMMM [de] YYYY')]),
        ];
    }

    /** @return array{string, string} */
    private function several(): array
    {
        $isUrgent = $this->documents->contains(fn (WalletDocument $document): bool => ExpiryStage::on($this->today, $this->expiresOn($document))?->isUrgent() === true);

        return [
            $this->urgent($isUrgent, $this->say('several', ['count' => (string) $this->documents->count()])),
            $this->documents->map(fn (WalletDocument $document): string => $this->say("the.{$document->kind->value}", ['name' => $document->holder->displayName()]).' '.$this->when($this->expiresOn($document)).'.')->implode("\n"),
        ];
    }

    private function urgent(bool $isUrgent, string $title): string
    {
        return $isUrgent ? $this->say('urgent', ['title' => mb_lcfirst($title)]) : $title;
    }

    private function when(CarbonImmutable $expiresOn): string
    {
        $days = (int) $this->today->diffInDays($expiresOn);

        return match (true) {
            $days < 0 => $this->say('when.expired'),
            $days === 0 => $this->say('when.today'),
            $days === 1 => $this->say('when.tomorrow'),
            $days < self::DAYS_WORTH_COUNTING => $this->say('when.days', ['count' => (string) $days]),
            default => $this->months((int) $this->today->diffInMonths($expiresOn)),
        };
    }

    private function months(int $months): string
    {
        return match (true) {
            $months >= 12 => $this->say('when.year'),
            $months <= 1 => $this->say('when.month'),
            default => $this->say('when.months', ['count' => (string) $months]),
        };
    }

    private function expiresOn(WalletDocument $document): CarbonImmutable
    {
        return $document->expiresOn() ?? $this->today;
    }

    /** @param array<string, string> $values */
    private function say(string $key, array $values = []): string
    {
        return __("wallet.{$key}", $values, self::LOCALE);
    }
}
