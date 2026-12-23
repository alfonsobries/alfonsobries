<?php

declare(strict_types=1);

namespace App\Http\Controllers;

use App\Events\SavingsChanged;
use App\Models\SavingsAccount;
use App\Models\SavingsDocument;
use App\Models\SavingsEntry;
use App\Models\SavingsGoal;
use App\Models\SavingsPayment;
use App\Models\User;
use App\Savings\SavingsPlan;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Http\Response;
use Illuminate\Support\Facades\DB;
use Illuminate\Validation\Rule;
use Illuminate\Validation\ValidationException;

/** The couple's shared savings. Every change answers with the whole picture. */
class SavingsController extends Controller
{
    private const string AMOUNT_LIMIT = '100000000';

    public function show(): JsonResponse
    {
        return $this->picture();
    }

    public function updateGoal(Request $request): JsonResponse
    {
        $validated = $request->validate([
            'name' => ['required', 'string', 'max:60'],
            'total' => ['required', 'numeric', 'gt:0', 'lt:'.self::AMOUNT_LIMIT],
            'starts_on' => ['required', 'date_format:Y-m-d'],
            'due_on' => ['required', 'date_format:Y-m-d', 'after:starts_on'],
        ]);

        DB::transaction(function () use ($validated): void {
            $goal = SavingsGoal::query()->lockForUpdate()->firstOrNew();
            $goal->fill($validated)->save();

            if ($goal->wasRecentlyCreated) {
                foreach (User::PARENTS as $member) {
                    $goal->accounts()->create(['name' => ucfirst($member), 'owner' => $member]);
                }
            }
        });

        return $this->changed();
    }

    public function storeAccount(Request $request): JsonResponse
    {
        SavingsGoal::query()->firstOrFail()->accounts()->create($this->validatedAccount($request));

        return $this->changed(201);
    }

    public function updateAccount(Request $request, SavingsAccount $account): JsonResponse
    {
        $account->update($this->validatedAccount($request));

        return $this->changed();
    }

    public function destroyAccount(SavingsAccount $account): JsonResponse
    {
        if ($account->entries()->exists()) {
            return response()->json(['message' => __('savings.account_in_use')], 409);
        }

        $account->delete();

        return $this->changed();
    }

    public function storeEntry(Request $request): JsonResponse
    {
        $validated = $this->validatedEntry($request);

        DB::transaction(function () use ($validated, $request): void {
            $this->ensureCovered($validated);
            SavingsEntry::query()->create([...$validated, 'user_id' => $request->user()->id]);
        });

        return $this->changed(201);
    }

    public function updateEntry(Request $request, SavingsEntry $entry): JsonResponse
    {
        $validated = $this->validatedEntry($request);

        DB::transaction(function () use ($validated, $entry): void {
            $this->ensureCovered($validated, $entry);
            $entry->update($validated);
        });

        return $this->changed();
    }

    public function destroyEntry(SavingsEntry $entry): JsonResponse
    {
        $entry->delete();

        return $this->changed();
    }

    public function document(SavingsDocument $document): Response
    {
        $contents = $document->contents();
        abort_if($contents === null, 404);

        return response($contents, 200, ['Content-Type' => $document->mime_type, 'Cache-Control' => 'private, no-store']);
    }

    /** @return array{name: string, owner?: string|null} */
    private function validatedAccount(Request $request): array
    {
        return $request->validate([
            'name' => ['required', 'string', 'max:40'],
            'owner' => ['present', 'nullable', Rule::in(User::PARENTS)],
        ]);
    }

    /** @return array{savings_account_id: int, amount: float, note?: string|null, happened_on: string} */
    private function validatedEntry(Request $request): array
    {
        $validated = $request->validate([
            'account_id' => ['required', 'integer', 'exists:savings_accounts,id'],
            'amount' => ['required', 'numeric', 'not_in:0', 'gt:-'.self::AMOUNT_LIMIT, 'lt:'.self::AMOUNT_LIMIT],
            'note' => ['present', 'nullable', 'string', 'max:200'],
            'happened_on' => ['required', 'date_format:Y-m-d', 'before_or_equal:'.SavingsPlan::today()->toDateString()],
        ]);

        return [
            'savings_account_id' => (int) $validated['account_id'],
            'amount' => round((float) $validated['amount'], 2),
            'note' => $validated['note'],
            'happened_on' => $validated['happened_on'],
        ];
    }

    /**
     * Nobody can take out more than the account holds.
     *
     * @param  array{savings_account_id: int, amount: float}  $entry
     */
    private function ensureCovered(array $entry, ?SavingsEntry $replaced = null): void
    {
        if ($entry['amount'] > 0) {
            return;
        }

        $account = SavingsAccount::query()->lockForUpdate()->findOrFail($entry['savings_account_id']);
        $balance = (float) $account->entries()->when($replaced, fn ($query, SavingsEntry $replaced) => $query->whereKeyNot($replaced->id))->sum('amount');

        if (round($balance + $entry['amount'], 2) < 0) {
            throw ValidationException::withMessages(['amount' => __('savings.not_enough', ['account' => $account->name])]);
        }
    }

    private function changed(int $status = 200): JsonResponse
    {
        SavingsChanged::dispatch();

        return $this->picture($status);
    }

    private function picture(int $status = 200): JsonResponse
    {
        $goal = SavingsGoal::query()->with(['accounts', 'entries', 'payments.documents', 'documents'])->first();

        if ($goal === null) {
            return response()->json(['data' => ['goal' => null, 'plan' => null, 'accounts' => [], 'entries' => [], 'payments' => [], 'documents' => []]], $status);
        }

        return response()->json(['data' => [
            'goal' => [
                'name' => $goal->name,
                'total' => (float) $goal->total,
                'starts_on' => $goal->starts_on->toDateString(),
                'due_on' => $goal->due_on->toDateString(),
            ],
            'plan' => (new SavingsPlan($goal, SavingsPlan::today()))->toApiPayload(),
            'accounts' => $goal->accounts->sortBy('id')->map(fn (SavingsAccount $account): array => [
                'id' => $account->id,
                'name' => $account->name,
                'owner' => $account->owner,
                'balance' => round((float) $goal->entries->where('savings_account_id', $account->id)->sum('amount'), 2),
            ])->values(),
            'entries' => $goal->entries->sortBy([['happened_on', 'desc'], ['id', 'desc']])->map(fn (SavingsEntry $entry): array => [
                'id' => $entry->id,
                'account_id' => $entry->savings_account_id,
                'amount' => (float) $entry->amount,
                'note' => $entry->note,
                'happened_on' => $entry->happened_on->toDateString(),
            ])->values(),
            'payments' => $goal->payments->sortBy([['paid_on', 'asc'], ['id', 'asc']])->map(fn (SavingsPayment $payment): array => [
                'id' => $payment->id,
                'name' => $payment->name,
                'amount' => (float) $payment->amount,
                'method' => $payment->method,
                'paid_on' => $payment->paid_on->toDateString(),
                'documents' => $payment->documents->map($this->presentDocument(...))->values(),
            ])->values(),
            'documents' => $goal->documents->whereNull('savings_payment_id')->map($this->presentDocument(...))->values(),
        ]], $status);
    }

    /** @return array{id: int, name: string, mime_type: string} */
    private function presentDocument(SavingsDocument $document): array
    {
        return ['id' => $document->id, 'name' => $document->name, 'mime_type' => $document->mime_type];
    }
}
