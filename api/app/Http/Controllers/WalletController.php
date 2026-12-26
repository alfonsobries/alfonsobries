<?php

declare(strict_types=1);

namespace App\Http\Controllers;

use App\Events\WalletChanged;
use App\Models\WalletDocument;
use App\Models\WalletFile;
use App\Wallet\DocumentKind;
use App\Wallet\Holder;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Http\Response;
use Illuminate\Http\UploadedFile;
use Illuminate\Validation\Rule;

/** The family's documents, the same for both parents. Every change answers with all of them. */
class WalletController extends Controller
{
    /** Encrypting takes several times the file's size in memory. */
    private const int MAX_KILOBYTES = 10_240;

    public function show(): JsonResponse
    {
        return $this->documents();
    }

    public function store(Request $request): JsonResponse
    {
        $validated = $request->validate([
            'holder' => ['required', Rule::enum(Holder::class)],
            'kind' => ['required', Rule::enum(DocumentKind::class), Rule::unique('wallet_documents')->where('holder', $request->string('holder')->toString())],
        ], ['kind.unique' => __('wallet.already_there')]);

        abort_unless(DocumentKind::from($validated['kind'])->canBelongTo(Holder::from($validated['holder'])), 422, __('wallet.wrong_holder'));

        WalletDocument::query()->create($validated);

        return $this->changed(201);
    }

    public function update(Request $request, WalletDocument $document): JsonResponse
    {
        $keys = $document->kind->fields();
        $rules = [];

        foreach ($keys as $key) {
            $rules["fields.{$key}"] = DocumentKind::isDate($key) ? ['nullable', 'date_format:Y-m-d'] : ['nullable', 'string', 'max:200'];
        }

        $validated = $request->validate([
            'fields' => ['present', 'array:'.implode(',', $keys)],
            ...$rules,
            'extras' => ['present', 'array', 'max:20'],
            'extras.*.label' => ['required', 'string', 'max:60'],
            'extras.*.value' => ['required', 'string', 'max:200'],
        ]);

        $previous = $document->expiresOn();
        $document->details = [
            'fields' => array_filter($validated['fields'], fn (?string $value): bool => $value !== null),
            'extras' => array_values(array_map(fn (array $extra): array => ['label' => $extra['label'], 'value' => $extra['value']], $validated['extras'])),
        ];

        if ($previous?->toDateString() !== $document->expiresOn()?->toDateString()) {
            $document->reminded_stage = null;
        }

        $document->save();

        return $this->changed();
    }

    public function destroy(WalletDocument $document): JsonResponse
    {
        $document->files->each->discard();
        $document->delete();

        return $this->changed();
    }

    /** Adds a scan, or puts it in the place of the ones there were. */
    public function storeFile(Request $request, WalletDocument $document): JsonResponse
    {
        $request->validate([
            'file' => ['required', 'file', 'mimetypes:application/pdf,image/jpeg,image/png', 'max:'.self::MAX_KILOBYTES],
            'replace' => ['sometimes', 'boolean'],
        ]);

        /** @var UploadedFile $file */
        $file = $request->file('file');
        $previous = $request->boolean('replace') ? $document->files()->get() : null;

        WalletFile::keep($document, (string) $file->getMimeType(), $file->getContent());
        $previous?->each->discard();

        return $this->changed(201);
    }

    public function file(WalletFile $file): Response
    {
        $contents = $file->contents();
        abort_if($contents === null, 404);

        return response($contents, 200, ['Content-Type' => $file->mime_type, 'Cache-Control' => 'private, no-store']);
    }

    public function destroyFile(WalletFile $file): JsonResponse
    {
        $file->discard();

        return $this->changed();
    }

    private function changed(int $status = 200): JsonResponse
    {
        WalletChanged::dispatch();

        return $this->documents($status);
    }

    private function documents(int $status = 200): JsonResponse
    {
        $documents = WalletDocument::query()->with('files')->orderBy('id')->get()
            ->filter(fn (WalletDocument $document): bool => $document->kind->isKnownTo((int) request()->header('X-App-Build')))->values();

        return response()->json(['data' => $documents->map(fn (WalletDocument $document): array => [
            'id' => $document->id,
            'kind' => $document->kind->value,
            'holder' => $document->holder->value,
            'fields' => (object) ($document->details['fields'] ?? []),
            'extras' => $document->details['extras'] ?? [],
            'files' => $document->files->sortBy('id')->map(fn (WalletFile $file): array => ['id' => $file->id, 'mime_type' => $file->mime_type])->values(),
        ])], $status);
    }
}
