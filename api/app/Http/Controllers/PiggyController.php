<?php

declare(strict_types=1);

namespace App\Http\Controllers;

use App\Events\PiggyChanged;
use App\Models\PiggyEntry;
use App\Models\PiggyWish;
use App\Piggy\Child;
use Carbon\CarbonImmutable;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Http\Response;
use Illuminate\Http\UploadedFile;
use Illuminate\Support\Facades\DB;
use Illuminate\Validation\ValidationException;

/** The children's piggy banks, kept by both parents. Every change answers with all of them. */
class PiggyController extends Controller
{
    private const int MAX_AMOUNT = 1_000_000;

    public function show(): JsonResponse
    {
        return $this->banks();
    }

    public function storeEntry(Request $request, Child $child): JsonResponse
    {
        $validated = $this->validatedEntry($request);
        $key = $request->validate(['key' => ['required', 'uuid']])['key'];

        $this->changingMoney($child, fn () => PiggyEntry::query()->firstOrCreate(['key' => $key], [...$validated, 'child' => $child, 'user_id' => $request->user()->id]));

        return $this->changed(201);
    }

    public function updateEntry(Request $request, PiggyEntry $entry): JsonResponse
    {
        $validated = $this->validatedEntry($request);

        if ($entry->piggy_wish_id !== null && $validated['amount'] > 0) {
            throw ValidationException::withMessages(['amount' => __('piggy.purchase_takes_out')]);
        }

        $this->changingMoney($entry->child, fn () => $entry->update($validated));

        return $this->changed();
    }

    public function destroyEntry(PiggyEntry $entry): JsonResponse
    {
        $this->changingMoney($entry->child, fn () => $entry->delete());

        return $this->changed();
    }

    public function storeWish(Request $request, Child $child): JsonResponse
    {
        $validated = $this->validatedWish($request);
        $wish = DB::transaction(function () use ($validated, $child): PiggyWish {
            $wish = PiggyWish::query()->create([...$validated, 'child' => $child]);
            $this->keepOneMain($wish);

            return $wish;
        });

        return $this->changed(201, $wish);
    }

    public function updateWish(Request $request, PiggyWish $wish): JsonResponse
    {
        $validated = $this->validatedWish($request);
        DB::transaction(function () use ($validated, $wish): void {
            $wish->update($validated);
            $this->keepOneMain($wish);
        });

        return $this->changed(200, $wish);
    }

    public function destroyWish(PiggyWish $wish): JsonResponse
    {
        $wish->delete();
        $wish->discardPicture();

        return $this->changed();
    }

    /** Pays for the wish with what the child has. */
    public function buyWish(Request $request, PiggyWish $wish): JsonResponse
    {
        $key = $request->validate(['key' => ['required', 'uuid']])['key'];

        $this->changingMoney($wish->child, function () use ($request, $wish, $key): void {
            if ($wish->purchase()->exists()) {
                return;
            }

            PiggyEntry::query()->create([
                'key' => $key,
                'child' => $wish->child,
                'user_id' => $request->user()->id,
                'piggy_wish_id' => $wish->id,
                'amount' => -$wish->price,
                'emoji' => $wish->emoji,
                'note' => $wish->name,
                'happened_on' => $this->today(),
            ]);
        });

        return $this->changed();
    }

    public function storePicture(Request $request, PiggyWish $wish): JsonResponse
    {
        $request->validate(['file' => ['required', 'file', 'mimetypes:image/png', 'max:8192']]);

        /** @var UploadedFile $file */
        $file = $request->file('file');
        $wish->keepPicture($file->getContent());

        return $this->changed(201);
    }

    public function picture(PiggyWish $wish): Response
    {
        $contents = $wish->pictureContents();
        abort_if($contents === null, 404);

        return response($contents, 200, ['Content-Type' => 'image/png', 'Cache-Control' => 'private, no-store']);
    }

    /** @return array{amount: int, emoji: string, note: string|null, happened_on: string} */
    private function validatedEntry(Request $request): array
    {
        return $request->validate([
            'amount' => ['required', 'integer', 'not_in:0', 'between:-'.self::MAX_AMOUNT.','.self::MAX_AMOUNT],
            'emoji' => ['required', 'string', 'max:32'],
            'note' => ['present', 'nullable', 'string', 'max:80'],
            'happened_on' => ['required', 'date_format:Y-m-d', 'before_or_equal:'.$this->today()],
        ]);
    }

    /** @return array{name: string, emoji: string, price: int, is_main: bool} */
    private function validatedWish(Request $request): array
    {
        return $request->validate([
            'name' => ['required', 'string', 'max:40'],
            'emoji' => ['required', 'string', 'max:32'],
            'price' => ['required', 'integer', 'between:1,'.self::MAX_AMOUNT],
            'is_main' => ['required', 'boolean'],
        ]);
    }

    private function keepOneMain(PiggyWish $wish): void
    {
        if ($wish->is_main) {
            PiggyWish::query()->where('child', $wish->child)->whereKeyNot($wish->id)->update(['is_main' => false]);
        }
    }

    /**
     * Nothing may leave a piggy bank owing money. Changes to one bank wait for
     * each other, also when it has no movements to lock yet.
     */
    private function changingMoney(Child $child, callable $change): void
    {
        cache()->lock("piggy:{$child->value}", 10)->block(5, fn () => DB::transaction(function () use ($child, $change): void {
            $change();

            if ((int) PiggyEntry::query()->where('child', $child)->sum('amount') < 0) {
                throw ValidationException::withMessages(['amount' => __('piggy.not_enough', ['child' => $child->displayName()])]);
            }
        }));
    }

    private function today(): string
    {
        return CarbonImmutable::now(config('family.timezone'))->toDateString();
    }

    private function changed(int $status = 200, ?PiggyWish $wish = null): JsonResponse
    {
        PiggyChanged::dispatch();

        return $this->banks($status, $wish);
    }

    private function banks(int $status = 200, ?PiggyWish $saved = null): JsonResponse
    {
        return response()->json(['data' => [
            // The one this request saved, so its picture can follow.
            'saved_wish_id' => $saved?->id,
            'banks' => array_map($this->bank(...), Child::cases()),
        ]], $status);
    }

    /** @return array<string, mixed> */
    private function bank(Child $child): array
    {
        $entries = PiggyEntry::query()->where('child', $child)->orderByDesc('happened_on')->orderByDesc('id')->get();
        $wishes = PiggyWish::query()->where('child', $child)->with('purchase')->orderByDesc('is_main')->orderBy('price')->orderBy('id')->get();

        return [
            'child' => $child->value,
            'balance' => (int) $entries->sum('amount'),
            'entries' => $entries->map(fn (PiggyEntry $entry): array => [
                'id' => $entry->id,
                'amount' => $entry->amount,
                'emoji' => $entry->emoji,
                'note' => $entry->note,
                'happened_on' => $entry->happened_on->toDateString(),
                'wish_id' => $entry->piggy_wish_id,
            ]),
            'wishes' => $wishes->map(fn (PiggyWish $wish): array => [
                'id' => $wish->id,
                'name' => $wish->name,
                'emoji' => $wish->emoji,
                'price' => $wish->price,
                'is_main' => $wish->is_main,
                'picture' => $wish->picture === null ? null : basename($wish->picture, '.png'),
                'bought_on' => $wish->purchase?->happened_on->toDateString(),
            ]),
        ];
    }
}
