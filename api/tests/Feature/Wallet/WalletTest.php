<?php

declare(strict_types=1);

use App\Events\WalletChanged;
use App\Models\User;
use App\Models\WalletDocument;
use App\Models\WalletFile;
use App\Notifications\DocumentsExpiringNotification;
use Illuminate\Http\UploadedFile;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Event;
use Illuminate\Support\Facades\Notification;
use Illuminate\Support\Facades\Storage;

beforeEach(function (): void {
    Notification::fake();
    Event::fake([WalletChanged::class]);
    Storage::fake('s3');
    $this->travelTo('2027-03-15T18:00:00Z');
    $this->alfonso = User::factory()->create(['family_member' => 'alfonso']);
    $this->saida = User::factory()->create(['family_member' => 'saida']);
});

function walletDocument(string $kind = 'passport', string $holder = 'regina', ?string $expiresOn = null): WalletDocument
{
    return WalletDocument::query()->create(['kind' => $kind, 'holder' => $holder, 'details' => ['fields' => array_filter(['number' => 'X00000001', 'expires_on' => $expiresOn]), 'extras' => []]]);
}

function pdf(string $text = 'scan'): UploadedFile
{
    return UploadedFile::fake()->createWithContent('scan.pdf', "%PDF-1.4\n{$text}");
}

it('shows both parents the same documents', function (): void {
    $this->actingAs($this->alfonso)->postJson(route('api.wallet.documents.store'), ['kind' => 'visa', 'holder' => 'andres'])->assertCreated();

    $this->actingAs($this->saida)->getJson(route('api.wallet.show'))->assertOk()
        ->assertJsonPath('data.0.kind', 'visa')->assertJsonPath('data.0.holder', 'andres')->assertJsonPath('data.0.files', []);
    // An empty map, not an empty list.
    expect($this->getJson(route('api.wallet.show'))->getContent())->toContain('"fields":{}');
    $this->postJson(route('api.wallet.documents.store'), ['kind' => 'visa', 'holder' => 'andres'])->assertJsonValidationErrors(['kind' => __('wallet.already_there')]);
    $this->postJson(route('api.wallet.documents.store'), ['kind' => 'visa', 'holder' => 'saida'])->assertCreated();
    Event::assertDispatchedTimes(WalletChanged::class, 2);
});

it('keeps what a document says encrypted', function (): void {
    $document = walletDocument();
    $body = ['fields' => ['number' => 'G99999999', 'expires_on' => '2031-04-05', 'curp' => null], 'extras' => [['label' => 'Folio', 'value' => '123']]];

    $this->actingAs($this->alfonso)->putJson(route('api.wallet.documents.update', $document), $body)->assertOk()
        ->assertJsonPath('data.0.fields', ['number' => 'G99999999', 'expires_on' => '2031-04-05'])
        ->assertJsonPath('data.0.extras', $body['extras']);

    expect(DB::table('wallet_documents')->value('details'))->not->toContain('G99999999')->not->toContain('2031');
});

it('refuses fields the document does not have and dates that do not exist', function (): void {
    $document = walletDocument();
    $this->actingAs($this->alfonso);

    $this->putJson(route('api.wallet.documents.update', $document), ['fields' => ['elector_key' => 'A'], 'extras' => []])->assertJsonValidationErrors('fields');
    $this->putJson(route('api.wallet.documents.update', $document), ['fields' => ['expires_on' => '2031-02-30'], 'extras' => []])->assertJsonValidationErrors('fields.expires_on');
    $this->putJson(route('api.wallet.documents.update', $document), ['fields' => [], 'extras' => [['label' => 'Folio']]])->assertJsonValidationErrors('extras.0.value');
});

it('keeps scans encrypted and gives them back as they were', function (): void {
    $document = walletDocument();

    $id = $this->actingAs($this->alfonso)->post(route('api.wallet.files.store', $document), ['file' => pdf('secret')])->assertCreated()
        ->assertJsonPath('data.0.files.0.mime_type', 'application/pdf')->json('data.0.files.0.id');

    $stored = WalletFile::query()->findOrFail($id);
    expect(Storage::disk('s3')->get($stored->path))->not->toContain('secret');
    $this->actingAs($this->saida)->get(route('api.wallet.files.show', $id))->assertOk()->assertHeader('Content-Type', 'application/pdf')->assertContent("%PDF-1.4\nsecret");
});

it('adds a second scan or replaces the ones there were', function (): void {
    $document = walletDocument();
    $this->actingAs($this->alfonso);

    $this->post(route('api.wallet.files.store', $document), ['file' => pdf('front')])->assertCreated();
    $this->post(route('api.wallet.files.store', $document), ['file' => UploadedFile::fake()->image('back.jpg')])->assertCreated()->assertJsonCount(2, 'data.0.files');
    $this->post(route('api.wallet.files.store', $document), ['file' => pdf('renewed'), 'replace' => '1'])->assertCreated()->assertJsonCount(1, 'data.0.files');

    expect(Storage::disk('s3')->allFiles('wallet'))->toHaveCount(1);
});

it('refuses other kinds of files and the ones too large', function (): void {
    $document = walletDocument();
    $this->actingAs($this->alfonso);

    // A fake file says it is what its name says; a real one is looked at.
    $path = (string) tempnam(sys_get_temp_dir(), 'scan');
    file_put_contents($path, 'just text');
    $this->postJson(route('api.wallet.files.store', $document), ['file' => new UploadedFile($path, 'scan.pdf', 'application/pdf', test: true)])->assertJsonValidationErrors('file');
    $this->postJson(route('api.wallet.files.store', $document), ['file' => UploadedFile::fake()->image('scan.jpg')->size(10_241)])->assertJsonValidationErrors('file');
    expect(Storage::disk('s3')->allFiles())->toBe([]);
});

it('deletes the stored scans with the document', function (): void {
    $document = walletDocument();
    WalletFile::keep($document, 'application/pdf', 'one');
    $file = WalletFile::keep($document, 'application/pdf', 'two');
    $this->actingAs($this->alfonso);

    $this->deleteJson(route('api.wallet.files.destroy', $file))->assertOk()->assertJsonCount(1, 'data.0.files');
    $this->deleteJson(route('api.wallet.documents.destroy', $document))->assertOk()->assertJsonPath('data', []);
    expect(Storage::disk('s3')->allFiles())->toBe([])->and(WalletFile::query()->count())->toBe(0);
});

it('is only for the parents', function (): void {
    $document = walletDocument();
    $file = WalletFile::keep($document, 'application/pdf', 'one');

    $this->getJson(route('api.wallet.show'))->assertUnauthorized();
    $this->actingAs(User::factory()->create(['family_member' => 'regina']));
    $this->getJson(route('api.wallet.show'))->assertForbidden();
    $this->getJson(route('api.wallet.files.show', $file))->assertForbidden();
    $this->postJson(route('api.wallet.files.store', $document), ['file' => pdf()])->assertForbidden();
});

it('reminds both parents once per stage', function (): void {
    walletDocument(expiresOn: '2028-03-16');
    $this->artisan('wallet:remind')->assertSuccessful();
    Notification::assertNothingSent();

    $this->travelTo('2027-03-16T18:00:00Z');
    $this->artisan('wallet:remind')->assertSuccessful();
    $this->artisan('wallet:remind')->assertSuccessful();
    Notification::assertSentToTimes($this->alfonso, DocumentsExpiringNotification::class, 1);
    Notification::assertSentToTimes($this->saida, DocumentsExpiringNotification::class, 1);

    // The day the next stage began was missed: it still arrives.
    $this->travelTo('2027-09-20T18:00:00Z');
    $this->artisan('wallet:remind')->assertSuccessful();
    Notification::assertSentToTimes($this->saida, DocumentsExpiringNotification::class, 2);
});

it('starts over when the document is renewed', function (): void {
    $document = walletDocument(expiresOn: '2027-03-20');
    $this->artisan('wallet:remind')->assertSuccessful();
    expect($document->refresh()->reminded_stage)->not->toBeNull();

    $this->actingAs($this->alfonso)->putJson(route('api.wallet.documents.update', $document), ['fields' => ['expires_on' => '2027-03-20', 'number' => 'X2'], 'extras' => []])->assertOk();
    expect($document->refresh()->reminded_stage)->not->toBeNull();
    $this->putJson(route('api.wallet.documents.update', $document), ['fields' => ['expires_on' => '2037-03-20'], 'extras' => []])->assertOk();
    expect($document->refresh()->reminded_stage)->toBeNull();
});

it('says how urgent it is', function (string $kind, string $expiresOn, string $title, string $body): void {
    walletDocument($kind, 'andres', $expiresOn);
    $this->artisan('wallet:remind')->assertSuccessful();

    Notification::assertSentTo($this->alfonso, DocumentsExpiringNotification::class, function (DocumentsExpiringNotification $notification) use ($title, $body): bool {
        $message = $notification->toApns($this->alfonso);
        expect($message->title)->toBe($title)->and($message->body)->toContain($body)->and($message->url)->toBe('alfonsobries://wallet');

        return true;
    });
})->with([
    ['passport', '2028-03-15', 'El pasaporte de Andrés vence en un año', 'el 15 de marzo de 2028'],
    ['passport', '2027-09-10', 'El pasaporte de Andrés vence en 5 meses', 'seis meses de vigencia'],
    ['visa', '2027-05-20', 'Urgente: la visa de Andrés vence en 2 meses', 'cuanto antes'],
    ['visa', '2027-04-14', 'Urgente: la visa de Andrés vence en 30 días', 'cuanto antes'],
    ['ine', '2027-06-15', 'Urgente: la INE de Andrés vence en 3 meses', 'cuanto antes'],
    ['ine', '2027-03-16', 'Urgente: la INE de Andrés vence mañana', 'cuanto antes'],
    ['ine', '2027-03-15', 'Urgente: la INE de Andrés vence hoy', 'cuanto antes'],
    ['visa', '2027-03-14', 'La visa de Andrés ya venció', 'Fue el 14 de marzo de 2027'],
]);

it('leaves out what is not worth a reminder', function (string $kind, string $expiresOn): void {
    walletDocument($kind, 'saida', $expiresOn);
    $this->artisan('wallet:remind')->assertSuccessful();

    Notification::assertNothingSent();
})->with([['ine', '2027-06-16'], ['license', '2027-06-15'], ['license', '2027-03-15'], ['license', '2027-03-01']]);

it('keeps everything a visa says', function (): void {
    $fields = ['number' => 'Z0000001', 'passport_number' => 'X00000001', 'entries' => 'M', 'issuing_post' => 'Guadalajara', 'nationality' => 'Mexicana', 'annotation' => 'Ejemplo'];

    $this->actingAs($this->saida)
        ->putJson(route('api.wallet.documents.update', walletDocument('visa')), ['fields' => $fields, 'extras' => []])
        ->assertOk()->assertJsonPath('data.0.fields', $fields);
});

it('puts several documents in one notification without their numbers', function (): void {
    walletDocument('passport', 'regina', '2027-12-01');
    walletDocument('visa', 'saida', '2027-03-10');
    $this->artisan('wallet:remind')->assertSuccessful();

    Notification::assertSentToTimes($this->alfonso, DocumentsExpiringNotification::class, 1);
    Notification::assertSentTo($this->alfonso, DocumentsExpiringNotification::class, function (DocumentsExpiringNotification $notification): bool {
        $message = $notification->toApns($this->alfonso);
        expect($message->title)->toBe('Urgente: 2 documentos por vencer')
            ->and($message->body)->toBe("La visa de Saida ya venció.\nEl pasaporte de Regina vence en 8 meses.")->not->toContain('X0000');

        return true;
    });
});

it('counts days as the family lives them', function (): void {
    walletDocument(expiresOn: '2027-03-15');
    // Already the 16th in UTC, still the 15th at home.
    $this->travelTo('2027-03-16T03:00:00Z');
    $this->artisan('wallet:remind')->assertSuccessful();

    Notification::assertSentTo($this->saida, DocumentsExpiringNotification::class, fn (DocumentsExpiringNotification $notification): bool => str_ends_with((string) $notification->toApns($this->saida)->title, 'vence hoy'));
});

it('hides new kinds from the builds that can not read them', function (): void {
    $this->actingAs($this->alfonso);
    $this->postJson(route('api.wallet.documents.store'), ['kind' => 'curp', 'holder' => 'regina'], ['X-App-Build' => '125'])->assertCreated()->assertJsonPath('data.0.kind', 'curp');
    walletDocument();

    $this->getJson(route('api.wallet.show'), ['X-App-Build' => '125'])->assertJsonCount(2, 'data');
    $this->getJson(route('api.wallet.show'), ['X-App-Build' => '124'])->assertJsonCount(1, 'data')->assertJsonPath('data.0.kind', 'passport');
    $this->flushHeaders()->getJson(route('api.wallet.show'))->assertJsonCount(1, 'data');
});

it('keeps what a CURP says', function (): void {
    $document = walletDocument('curp');
    $fields = ['curp' => 'EEEE800101HJCXXX09', 'name' => 'EJEMPLO', 'birth_date' => '1980-01-01', 'registered_in' => 'Jalisco'];

    $this->actingAs($this->alfonso)->putJson(route('api.wallet.documents.update', $document), ['fields' => $fields, 'extras' => []])->assertOk();

    expect($document->refresh()->details['fields'])->toBe($fields);
});

it('keeps the marriage certificate with the family and the rest with someone', function (): void {
    $this->actingAs($this->alfonso)->withHeader('X-App-Build', '125');

    $this->postJson(route('api.wallet.documents.store'), ['kind' => 'marriage', 'holder' => 'family'])->assertCreated()->assertJsonPath('data.0.holder', 'family');
    $this->postJson(route('api.wallet.documents.store'), ['kind' => 'marriage', 'holder' => 'saida'])->assertUnprocessable();
    $this->postJson(route('api.wallet.documents.store'), ['kind' => 'birth', 'holder' => 'family'])->assertUnprocessable();
    $this->postJson(route('api.wallet.documents.store'), ['kind' => 'birth', 'holder' => 'saida'])->assertCreated();
});
