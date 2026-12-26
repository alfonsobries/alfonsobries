<?php

declare(strict_types=1);

namespace App\Console\Commands;

use App\Models\User;
use App\Models\WalletDocument;
use App\Notifications\DocumentsExpiringNotification;
use App\Wallet\ExpiryStage;
use Carbon\CarbonImmutable;
use Illuminate\Console\Command;

class RemindExpiringDocuments extends Command
{
    protected $signature = 'wallet:remind';

    protected $description = 'Tell both parents which documents got closer to expiring';

    public function handle(): int
    {
        $today = CarbonImmutable::parse(CarbonImmutable::now(config('family.timezone'))->toDateString(), 'UTC');

        $due = WalletDocument::query()->get()
            ->filter(function (WalletDocument $document) use ($today): bool {
                $expiresOn = $document->expiresOn();
                $stage = $expiresOn === null ? null : ExpiryStage::on($today, $expiresOn);

                return $stage !== null && $stage !== $document->reminded_stage;
            })
            ->sortBy(fn (WalletDocument $document): string => (string) $document->expiresOn()?->toDateString())
            ->values();

        if ($due->isEmpty()) {
            return self::SUCCESS;
        }

        foreach (User::query()->whereIn('family_member', User::PARENTS)->get() as $parent) {
            $parent->notify(new DocumentsExpiringNotification($due, $today));
        }

        foreach ($due as $document) {
            /** @var CarbonImmutable $expiresOn */
            $expiresOn = $document->expiresOn();
            $document->update(['reminded_stage' => ExpiryStage::on($today, $expiresOn)]);
        }

        return self::SUCCESS;
    }
}
