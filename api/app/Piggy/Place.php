<?php

declare(strict_types=1);

namespace App\Piggy;

/** Where a child's money really is. */
enum Place: string
{
    /** Kept by the parents, who only write it down. */
    case Parents = 'parents';
    /** In the child's own piggy bank at home. */
    case Piggy = 'piggy';
}
