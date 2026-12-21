<?php

declare(strict_types=1);

namespace App\Console\Commands;

use App\Plugs\PlugAutomation;
use App\Plugs\PlugException;
use Illuminate\Console\Command;

class RunPlugs extends Command
{
    protected $signature = 'plugs:run';

    protected $description = 'Switch the plugs at their hours, when a timer ends and when nobody is home';

    public function handle(PlugAutomation $automation): int
    {
        try {
            $automation->run();
        } catch (PlugException $exception) {
            report($exception);

            return self::FAILURE;
        }

        return self::SUCCESS;
    }
}
