<?php

declare(strict_types=1);

namespace App\Console\Commands;

use App\Models\SavingsEntry;
use App\Models\SavingsGoal;
use App\Models\User;
use App\Notifications\SavingsReminderNotification;
use App\Savings\SavingsPlan;
use Illuminate\Console\Command;

class RemindSavings extends Command
{
    protected $signature = 'savings:remind';

    protected $description = 'On the last day of the month, ask each parent for the savings they have not recorded';

    public function handle(): int
    {
        $goal = SavingsGoal::query()->with(['accounts', 'entries', 'payments'])->first();

        if ($goal === null) {
            return self::SUCCESS;
        }

        $plan = new SavingsPlan($goal, SavingsPlan::today());

        if (! $plan->today->isLastOfMonth() || ! $plan->hasStarted || $plan->monthsLeft === 0 || $plan->remaining <= 0) {
            return self::SUCCESS;
        }

        $month = $plan->today->format('Y-m');
        $entries = $goal->entries->filter(fn (SavingsEntry $entry): bool => $entry->happened_on->format('Y-m') === $month);

        foreach (User::query()->whereIn('family_member', User::PARENTS)->get() as $parent) {
            $own = $goal->accounts->where('owner', $parent->family_member)->modelKeys();

            // Either of them may record the other's savings.
            if ($entries->contains(fn (SavingsEntry $entry): bool => $entry->user_id === $parent->id || in_array($entry->savings_account_id, $own, true))) {
                continue;
            }

            $parent->notify(new SavingsReminderNotification($plan->savedThisMonth, $plan->monthly, $plan->remaining, $goal->due_on));
        }

        return self::SUCCESS;
    }
}
