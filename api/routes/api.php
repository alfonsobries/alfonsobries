<?php

use App\Http\Controllers\AiModelController;
use App\Http\Controllers\AppleAuthController;
use App\Http\Controllers\ArticleController;
use App\Http\Controllers\AssistantController;
use App\Http\Controllers\BlockPlanController;
use App\Http\Controllers\BoxController;
use App\Http\Controllers\BoxItemController;
use App\Http\Controllers\BoxItemDescriptionController;
use App\Http\Controllers\ChatController;
use App\Http\Controllers\ChatMessageController;
use App\Http\Controllers\ClimateController;
use App\Http\Controllers\ContactFormController;
use App\Http\Controllers\ConversationController;
use App\Http\Controllers\DeviceLinkController;
use App\Http\Controllers\DraftArticleController;
use App\Http\Controllers\ExpenseCategoryController;
use App\Http\Controllers\ExpenseController;
use App\Http\Controllers\ExpenseSummaryController;
use App\Http\Controllers\HomeMessageController;
use App\Http\Controllers\LocationPointController;
use App\Http\Controllers\LogoutController;
use App\Http\Controllers\MachineController;
use App\Http\Controllers\PaymentAccountController;
use App\Http\Controllers\PiggyController;
use App\Http\Controllers\PlugController;
use App\Http\Controllers\ProjectController;
use App\Http\Controllers\PushTokenController;
use App\Http\Controllers\ResumeControler;
use App\Http\Controllers\RoutineController;
use App\Http\Controllers\SavingsController;
use App\Http\Controllers\SlugHistoryController;
use App\Http\Controllers\StatusController;
use App\Http\Controllers\TelegramHomeWebhookController;
use App\Http\Controllers\TelegramLinkController;
use App\Http\Controllers\TempFileController;
use App\Http\Controllers\TypoFormController;
use App\Http\Controllers\UnlockRequestController;
use App\Http\Controllers\WalletController;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Broadcast;
use Illuminate\Support\Facades\Route;

Route::get('/status', StatusController::class)->name('status');

// Secret-token webhook (no session) — Telegram updates for the home bot.
Route::post('/telegram/home/webhook', TelegramHomeWebhookController::class)->name('telegram.home.webhook');

Route::prefix('auth')->name('auth.')->group(function () {
    Route::post('/apple', AppleAuthController::class)->name('apple');
    Route::post('/logout', LogoutController::class)->middleware('auth:sanctum')->name('logout');

    Route::controller(DeviceLinkController::class)->prefix('devices')->name('devices.')->group(function () {
        Route::post('/', 'store')->middleware('throttle:10,1')->name('store');
        Route::post('/{code}/claim', 'claim')->whereAlphaNumeric('code')->name('claim');
        Route::middleware(['auth:sanctum', 'parent'])->group(function () {
            Route::get('/{code}', 'show')->whereAlphaNumeric('code')->name('show');
            Route::post('/{code}/approve', 'approve')->whereAlphaNumeric('code')->name('approve');
        });
    });
});

Route::middleware('auth:sanctum')->get('/user', function (Request $request) {
    return $request->user();
})->name('user');

Route::middleware('auth:sanctum')->group(function () {
    Route::post('/push-tokens', [PushTokenController::class, 'store'])->name('push-tokens.store');

    Route::get('/assistants', [AssistantController::class, 'index'])->name('assistants.index');

    Route::get('/conversations', [ConversationController::class, 'index'])->name('conversations.index');
    Route::post('/conversations', [ConversationController::class, 'store'])->name('conversations.store');
    Route::get('/conversations/{conversation}', [ConversationController::class, 'show'])->name('conversations.show');
    Route::delete('/conversations/{conversation}', [ConversationController::class, 'destroy'])->name('conversations.destroy');
    Route::post('/conversations/{conversation}/messages', [ChatMessageController::class, 'store'])->name('conversations.messages.store');

    Route::get('/chat-messages/{chatMessage}', [ChatMessageController::class, 'show'])->name('chat-messages.show');

    Route::get('/machine', MachineController::class)->name('machine.show');

    Route::get('/ai-models', [AiModelController::class, 'index'])->name('ai-models.index');
    Route::put('/ai-models', [AiModelController::class, 'update'])->name('ai-models.update');

    Route::middleware('parent')->group(function () {
        Route::get('/unlock-requests', [UnlockRequestController::class, 'index'])->name('unlock-requests.index');
        Route::post('/unlock-requests', [UnlockRequestController::class, 'store'])->name('unlock-requests.store');
        Route::get('/unlock-requests/{unlockRequest}', [UnlockRequestController::class, 'show'])->whereNumber('unlockRequest')->name('unlock-requests.show');
        Route::post('/unlock-requests/{unlockRequest}/answer', [UnlockRequestController::class, 'answer'])->whereNumber('unlockRequest')->name('unlock-requests.answer');

        Route::get('/block-plan', [BlockPlanController::class, 'show'])->name('block-plan.show');
        Route::put('/block-plan', [BlockPlanController::class, 'update'])->name('block-plan.update');

        Route::controller(RoutineController::class)->prefix('routines/{routine}')->name('routines.')->whereIn('routine', ['gimnasio', 'plantas'])->group(function () {
            Route::get('/', 'show')->name('show');
            Route::put('/', 'update')->name('update');
            Route::put('/days/{day}', 'day')->where('day', '\d{4}-\d{2}-\d{2}')->name('days.update');
        });

        Route::controller(PlugController::class)->name('plugs.')->group(function () {
            Route::get('/plugs', 'index')->name('index');
            Route::post('/plugs/link', 'link')->middleware('throttle:10,1')->name('link');
            Route::post('/plugs/link/{token}/claim', 'claim')->name('claim');
            Route::delete('/plugs/link', 'unlink')->name('unlink');
            Route::patch('/plugs/{plug}', 'update')->where('plug', '[A-Za-z0-9_.]+')->name('update');
            Route::post('/plugs/{plug}/rules', 'storeRule')->where('plug', '[A-Za-z0-9_.]+')->name('rules.store');
            Route::put('/plug-rules/{rule}', 'updateRule')->whereNumber('rule')->name('rules.update');
            Route::delete('/plug-rules/{rule}', 'destroyRule')->whereNumber('rule')->name('rules.destroy');
        });

        Route::controller(SavingsController::class)->prefix('savings')->name('savings.')->group(function () {
            Route::get('/', 'show')->name('show');
            Route::put('/goal', 'updateGoal')->name('goal.update');
            Route::post('/accounts', 'storeAccount')->name('accounts.store');
            Route::put('/accounts/{account}', 'updateAccount')->whereNumber('account')->name('accounts.update');
            Route::delete('/accounts/{account}', 'destroyAccount')->whereNumber('account')->name('accounts.destroy');
            Route::post('/entries', 'storeEntry')->name('entries.store');
            Route::put('/entries/{entry}', 'updateEntry')->whereNumber('entry')->name('entries.update');
            Route::delete('/entries/{entry}', 'destroyEntry')->whereNumber('entry')->name('entries.destroy');
            Route::get('/documents/{document}', 'document')->whereNumber('document')->name('documents.show');
        });

        Route::controller(PiggyController::class)->prefix('piggy')->name('piggy.')->group(function () {
            Route::get('/', 'show')->name('show');
            Route::post('/{child}/entries', 'storeEntry')->name('entries.store');
            Route::put('/entries/{entry}', 'updateEntry')->whereNumber('entry')->name('entries.update');
            Route::delete('/entries/{entry}', 'destroyEntry')->whereNumber('entry')->name('entries.destroy');
            Route::post('/{child}/wishes', 'storeWish')->name('wishes.store');
            Route::put('/wishes/{wish}', 'updateWish')->whereNumber('wish')->name('wishes.update');
            Route::delete('/wishes/{wish}', 'destroyWish')->whereNumber('wish')->name('wishes.destroy');
            Route::post('/wishes/{wish}/buy', 'buyWish')->whereNumber('wish')->name('wishes.buy');
            Route::post('/wishes/{wish}/picture', 'storePicture')->whereNumber('wish')->name('wishes.picture.store');
            Route::get('/wishes/{wish}/picture', 'picture')->whereNumber('wish')->name('wishes.picture.show');
        });

        Route::controller(WalletController::class)->prefix('wallet')->name('wallet.')->group(function () {
            Route::get('/', 'show')->name('show');
            Route::post('/documents', 'store')->name('documents.store');
            Route::put('/documents/{document}', 'update')->whereNumber('document')->name('documents.update');
            Route::delete('/documents/{document}', 'destroy')->whereNumber('document')->name('documents.destroy');
            Route::post('/documents/{document}/files', 'storeFile')->whereNumber('document')->name('files.store');
            Route::get('/files/{file}', 'file')->whereNumber('file')->name('files.show');
            Route::delete('/files/{file}', 'destroyFile')->whereNumber('file')->name('files.destroy');
        });

        Route::get('/climate', [ClimateController::class, 'index'])->name('climate.index');
        Route::patch('/climate/units/{unit}', [ClimateController::class, 'update'])->whereNumber('unit')->name('climate.units.update');
        Route::get('/climate/automation', [ClimateController::class, 'automation'])->name('climate.automation.show');
        Route::patch('/climate/automation', [ClimateController::class, 'updateAutomation'])->name('climate.automation.update');
        Route::post('/presence', [ClimateController::class, 'presence'])->name('presence.store');

        Route::get('/boxes', [BoxController::class, 'index'])->name('boxes.index');
        Route::post('/boxes', [BoxController::class, 'store'])->name('boxes.store');
        Route::get('/boxes/labels', [BoxController::class, 'labels'])->name('boxes.labels');
        Route::get('/boxes/{box}', [BoxController::class, 'show'])->name('boxes.show');
        Route::patch('/boxes/{box}', [BoxController::class, 'update'])->name('boxes.update');
        Route::delete('/boxes/{box}', [BoxController::class, 'destroy'])->name('boxes.destroy');
        Route::post('/boxes/{box}/items', [BoxItemController::class, 'store'])->name('boxes.items.store');
        Route::post('/box-items/describe', BoxItemDescriptionController::class)->name('box-items.describe');
        Route::patch('/box-items/{boxItem}', [BoxItemController::class, 'update'])->name('box-items.update');
        Route::delete('/box-items/{boxItem}', [BoxItemController::class, 'destroy'])->name('box-items.destroy');
    });

    Route::get('/home/messages', [HomeMessageController::class, 'index'])->name('home.messages.index');
    Route::post('/home/messages', [HomeMessageController::class, 'store'])->name('home.messages.store');
    Route::get('/home/messages/{homeMessage}', [HomeMessageController::class, 'show'])->name('home.messages.show');
    Route::post('/home/messages/{homeMessage}/stop', [HomeMessageController::class, 'stop'])->name('home.messages.stop');
    Route::post('/home/messages/{homeMessage}/retry', [HomeMessageController::class, 'retry'])->name('home.messages.retry');

    Route::get('/chats', [ChatController::class, 'index'])->name('chats.index');
    Route::get('/chats/{chat}/messages', [ChatController::class, 'messages'])->name('chats.messages');
    Route::patch('/chats/{chat}', [ChatController::class, 'update'])->name('chats.update');
    Route::delete('/chats/{chat}', [ChatController::class, 'destroy'])->name('chats.destroy');

    Route::post('/location-points', [LocationPointController::class, 'store'])->name('location-points.store');
    Route::delete('/location-points', [LocationPointController::class, 'destroy'])->name('location-points.destroy');

    Route::get('/expenses', [ExpenseController::class, 'index'])->name('expenses.index');
    Route::post('/expenses', [ExpenseController::class, 'store'])->name('expenses.store');
    Route::get('/expenses/summary', ExpenseSummaryController::class)->name('expenses.summary');
    Route::get('/expenses/{expense}', [ExpenseController::class, 'show'])->name('expenses.show');
    Route::patch('/expenses/{expense}', [ExpenseController::class, 'update'])->name('expenses.update');
    Route::delete('/expenses/{expense}', [ExpenseController::class, 'destroy'])->name('expenses.destroy');
    Route::post('/expenses/{expense}/restore', [ExpenseController::class, 'restore'])->whereNumber('expense')->name('expenses.restore');

    Route::get('/expense-categories', [ExpenseCategoryController::class, 'index'])->name('expense-categories.index');
    Route::post('/expense-categories', [ExpenseCategoryController::class, 'store'])->name('expense-categories.store');
    Route::put('/expense-categories/order', [ExpenseCategoryController::class, 'reorder'])->name('expense-categories.reorder');
    Route::patch('/expense-categories/{expenseCategory}', [ExpenseCategoryController::class, 'update'])->name('expense-categories.update');
    Route::delete('/expense-categories/{expenseCategory}', [ExpenseCategoryController::class, 'destroy'])->name('expense-categories.destroy');

    Route::get('/payment-accounts', [PaymentAccountController::class, 'index'])->name('payment-accounts.index');
    Route::post('/payment-accounts', [PaymentAccountController::class, 'store'])->name('payment-accounts.store');
    Route::patch('/payment-accounts/{paymentAccount}', [PaymentAccountController::class, 'update'])->name('payment-accounts.update');
    Route::delete('/payment-accounts/{paymentAccount}', [PaymentAccountController::class, 'destroy'])->name('payment-accounts.destroy');

    Route::get('/telegram', [TelegramLinkController::class, 'show'])->name('telegram.show');
    Route::post('/telegram', [TelegramLinkController::class, 'store'])->name('telegram.store');
    Route::delete('/telegram', [TelegramLinkController::class, 'destroy'])->name('telegram.destroy');

    Route::post('/temp-files/presign', [TempFileController::class, 'presign'])->name('temp-files.presign');

    // The framework's /broadcasting/auth route is session-guarded; this one
    // authorizes the app's private channels with a Sanctum bearer token.
    Route::post('/broadcasting/auth', fn (Request $request) => Broadcast::auth($request))->name('broadcasting.auth');
});

Route::name('articles.')
    ->prefix('/articles')
    ->controller(ArticleController::class)
    ->group(function () {
        Route::get('/', 'index')->name('index');
        Route::get('/{article:slug}', 'show')->name('show');
    });

if (config('site.secret_prefix')) {
    Route::name('draft_articles.')->prefix(config('site.secret_prefix'))->group(function () {
        Route::get('/articles/slugs', [DraftArticleController::class, 'slugs'])->name('slugs');
        Route::get('/articles/{article:slug}', [DraftArticleController::class, 'show'])->name('show');
    });
}

Route::get('/projects', ProjectController::class)->name('projects.index');
Route::get('/resume', ResumeControler::class)->name('resume');
Route::get('/resume/pdf', [ResumeControler::class, 'pdf'])->name('resume.pdf');
Route::post('/contact', ContactFormController::class)->name('contact');
Route::post('/typo', TypoFormController::class)->name('typo');
Route::get('/slug-history', SlugHistoryController::class)->name('slug-history.index');
