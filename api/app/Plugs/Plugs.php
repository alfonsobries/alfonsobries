<?php

declare(strict_types=1);

namespace App\Plugs;

use Illuminate\Contracts\Cache\Repository as Cache;

/**
 * The home's plugs. Each outlet of a power strip counts as a plug of its own.
 *
 * The account can hold anything, a door lock included: only what is in a plug
 * category and is a switch is listed, and nothing else can be sent a command.
 *
 * @phpstan-type Plug array{id: string, name: string, online: bool, is_on: bool, watts: float|null}
 */
class Plugs
{
    /** Tuya's categories for sockets and power strips. */
    private const array CATEGORIES = ['cz', 'pc'];

    private const string SWITCHES = '/^switch(_usb)?_?\d*$/';

    /** The cloud can take this long to repeat a change that it already accepted. */
    private const int SETTLE_SECONDS = 8;

    public function __construct(private readonly TuyaClient $tuya, private readonly Cache $cache) {}

    public function isLinked(): bool
    {
        return $this->tuya->isLinked();
    }

    /** @return list<Plug> */
    public function all(): array
    {
        $plugs = array_merge(...array_map($this->outlets(...), $this->tuya->devices()));
        usort($plugs, fn (array $a, array $b): int => strnatcasecmp($a['name'], $b['name']));

        return $plugs;
    }

    /** @return Plug */
    public function find(string $id): array
    {
        return array_find($this->all(), fn (array $plug): bool => $plug['id'] === $id)
            ?? throw new PlugException('That is not one of the plugs.', PlugFailure::Unknown);
    }

    /** @return Plug */
    public function switch(string $id, bool $on): array
    {
        $plug = $this->find($id);

        if (! $plug['online']) {
            throw new PlugException('The plug is offline.', PlugFailure::Offline);
        }

        [, $device, $code] = explode('.', $id);
        $this->tuya->command($device, $code, $on);
        $this->cache->put("plugs.sent.{$id}", $on, self::SETTLE_SECONDS);

        return [...$plug, 'is_on' => $on, 'watts' => $on ? $plug['watts'] : null];
    }

    /**
     * @param  array<string, mixed>  $device
     * @return list<Plug>
     */
    private function outlets(array $device): array
    {
        $id = (string) ($device['id'] ?? '');

        if (! in_array($device['category'] ?? null, self::CATEGORIES, true) || preg_match('/^[A-Za-z0-9]+$/', $id) !== 1) {
            return [];
        }

        $status = array_column(is_array($device['status'] ?? null) ? $device['status'] : [], 'value', 'code');
        $switches = array_filter($status, fn (mixed $value, string $code): bool => is_bool($value) && preg_match(self::SWITCHES, $code) === 1, ARRAY_FILTER_USE_BOTH);
        ksort($switches, SORT_NATURAL);
        $name = trim((string) ($device['name'] ?? '')) ?: 'Conector';
        $watts = count($switches) === 1 && is_numeric($status['cur_power'] ?? null) ? $this->watts($id, (float) $status['cur_power']) : null;
        $outlets = [];

        foreach (array_keys($switches) as $index => $code) {
            $plug = "tuya.{$id}.{$code}";
            $isOn = (bool) $this->cache->get("plugs.sent.{$plug}", $switches[$code]);
            $outlets[] = [
                'id' => $plug,
                'name' => match (true) {
                    count($switches) === 1 => $name,
                    str_starts_with($code, 'switch_usb') => "{$name} USB",
                    default => $name.' '.($index + 1),
                },
                'online' => (bool) ($device['online'] ?? false),
                'is_on' => $isOn,
                'watts' => $isOn ? $watts : null,
            ];
        }

        return $outlets;
    }

    private function watts(string $device, float $value): float
    {
        try {
            $scale = (int) ($this->tuya->ranges($device)['cur_power']['scale'] ?? 1);
        } catch (PlugException) {
            // The usual one: a decorative number never hides the switch.
            $scale = 1;
        }

        return round($value / 10 ** $scale, 1);
    }
}
