<?php

declare(strict_types=1);

namespace App\Plugs;

enum PlugFailure: string
{
    case Unreachable = 'unreachable';
    /** The account was unlinked or its session ended: somebody has to link it again. */
    case NotLinked = 'not_linked';
    case Offline = 'plug_offline';
    case Unknown = 'unknown_plug';
    case BadCode = 'bad_code';
}
