<?php

use Illuminate\Foundation\Inspiring;
use Illuminate\Support\Facades\Artisan;
use Illuminate\Support\Facades\Schedule;

Artisan::command('inspire', function () {
    $this->comment(Inspiring::quote());
})->purpose('Display an inspiring quote');

Schedule::command('climate:enforce')->everyMinute()->withoutOverlapping();
Schedule::command('plugs:run')->everyMinute()->withoutOverlapping(5);
Schedule::command('savings:remind')->dailyAt('10:00')->timezone(config('family.timezone'));
Schedule::command('wallet:remind')->dailyAt('09:00')->timezone(config('family.timezone'));
