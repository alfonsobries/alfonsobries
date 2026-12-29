<?php

declare(strict_types=1);

namespace Database\Seeders;

use App\Models\Assistant;
use App\Models\Box;
use App\Models\Chat;
use App\Models\Conversation;
use App\Models\Expense;
use App\Models\ExpenseCategory;
use App\Models\HomeMessage;
use App\Models\PaymentAccount;
use App\Models\PiggyEntry;
use App\Models\PiggyWish;
use App\Models\SavingsDocument;
use App\Models\SavingsGoal;
use App\Models\User;
use App\Models\WalletDocument;
use Illuminate\Database\Seeder;
use Illuminate\Support\Str;
use RuntimeException;

/**
 * Believable data to run the iOS app against a local API. The couple's ids are
 * far above the real ones because local and production share a socket server,
 * whose private channels are named after the user id.
 */
class NativeAppSeeder extends Seeder
{
    public function run(): void
    {
        if (app()->isProduction()) {
            throw new RuntimeException('This seeder is for local databases only.');
        }

        User::whereIn('family_member', User::PARENTS)->delete();

        $alfonso = $this->person(900_001, 'Alfonso', 'alfonso');
        $saida = $this->person(900_002, 'Saida', 'saida');

        $this->expenses($alfonso, $saida);
        $this->savings($alfonso, $saida);
        $this->wallet();
        $this->piggyBanks($alfonso);
        $this->boxes();
        $this->chats($alfonso);
        $this->translations($alfonso);

        foreach ([$alfonso, $saida] as $user) {
            $this->command->info($user->family_member.': '.$user->createToken('local')->plainTextToken);
        }
    }

    private function person(int $id, string $name, string $member): User
    {
        return User::factory()->create(['id' => $id, 'name' => $name, 'email' => "{$member}@example.test", 'family_member' => $member]);
    }

    private function expenses(User $alfonso, User $saida): void
    {
        $categories = ExpenseCategory::active()->ordered()->get();
        $accounts = collect([
            PaymentAccount::factory()->create(['name' => 'Amex', 'emoji' => '💳', 'kind' => 'credit_card', 'last4' => '1005', 'owner' => 'alfonso']),
            PaymentAccount::factory()->create(['name' => 'BBVA', 'emoji' => '💙', 'kind' => 'debit_card', 'last4' => '4821', 'owner' => 'saida']),
            PaymentAccount::factory()->create(['name' => 'Efectivo', 'emoji' => '💵', 'kind' => 'cash', 'last4' => null, 'owner' => null]),
        ]);

        $items = [
            ['Súper de la semana', 'Chedraui', '🛒', 1842.5, 'uper'], ['Café', 'Starbucks', '☕', 98, 'af'],
            ['Gasolina', 'Pemex', '⛽', 950, 'ransp'], ['Luz', 'CFE', '💡', 830, 'ervicio'],
            ['Tacos', 'El Califa', '🌮', 412, 'estaur'], ['Farmacia', 'Farmacias Guadalajara', '💊', 276.4, 'alud'],
            ['Internet', 'Telmex', '📶', 599, 'ervicio'], ['Cena de aniversario', 'Rosetta', '🍷', 2350, 'estaur'],
            ['Pan', 'Panadería Rosetta', '🥐', 145, 'af'], ['Uniformes', 'Liverpool', '👕', 1290, 'opa'],
            ['Uber', null, '🚕', 132, 'ransp'], ['Fruta', 'Mercado', '🍎', 220, 'uper'],
        ];

        foreach (range(0, 59) as $index) {
            [$description, $merchant, $emoji, $amount, $hint] = $items[$index % count($items)];

            Expense::factory()->create([
                'user_id' => $index % 3 === 0 ? $saida->id : $alfonso->id,
                'paid_by' => $index % 3 === 0 ? 'saida' : 'alfonso',
                'expense_category_id' => ($categories->first(fn (ExpenseCategory $category): bool => str_contains($category->name, $hint)) ?? $categories->last())->id,
                'payment_account_id' => $accounts[$index % 3]->id,
                'amount' => round($amount * (0.8 + ($index % 5) / 10), 2),
                'currency' => 'MXN',
                'description' => $description,
                'merchant' => $merchant,
                'emoji' => $emoji,
                'note' => null,
                'spent_at' => now()->subHours(3 + $index * 22),
            ]);
        }
    }

    private function savings(User $alfonso, User $saida): void
    {
        SavingsGoal::query()->delete();

        $goal = SavingsGoal::query()->create(['name' => 'Departamento', 'total' => 1_500_000, 'starts_on' => now()->subMonths(8)->startOfMonth(), 'due_on' => now()->addMonths(26)->startOfMonth()->addDays(14)]);

        foreach ([['Apartado', 20_000, 'Transferencia', 10], ['Enganche', 280_000, 'Efectivo', 9]] as [$name, $amount, $method, $monthsAgo]) {
            $payment = $goal->payments()->create(['name' => $name, 'amount' => $amount, 'method' => $method, 'paid_on' => now()->subMonths($monthsAgo)]);
            SavingsDocument::keep($goal, $payment, 'Recibo', 'image/png', (string) base64_decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==', true));
        }

        foreach ([[$alfonso, 'Alfonso', 21_000], [$saida, 'Saida', 14_500]] as [$user, $name, $amount]) {
            $account = $goal->accounts()->create(['name' => $name, 'owner' => $user->family_member]);

            foreach (range(0, 8) as $monthsAgo) {
                $account->entries()->create(['user_id' => $user->id, 'amount' => $amount + ($monthsAgo % 3) * 2_500, 'happened_on' => now()->subMonthsNoOverflow($monthsAgo)->startOfMonth()]);
            }
        }

        $goal->accounts->firstOrFail()->entries()->create(['user_id' => $alfonso->id, 'amount' => -8_000, 'note' => 'Llantas del coche', 'happened_on' => now()->subMonths(2)]);
    }

    private function piggyBanks(User $alfonso): void
    {
        PiggyEntry::query()->delete();
        PiggyWish::query()->delete();

        $entries = [
            ['regina', 100, '👵', 'De la abuela', 40], ['regina', 85, '🍋', 'Vendió limonada', 21], ['regina', -30, '🍦', 'Un helado', 12], ['regina', 50, '🦷', 'Ratón de los dientes', 3],
            ['andres', 50, '🎂', 'Cumpleaños', 30], ['andres', 20, '🧹', null, 5, 'piggy'],
        ];

        foreach ($entries as $entry) {
            [$child, $amount, $emoji, $note, $days] = $entry;
            PiggyEntry::query()->create(['place' => $entry[5] ?? 'parents', 'key' => (string) Str::uuid7(), 'child' => $child, 'user_id' => $alfonso->id, 'amount' => $amount, 'emoji' => $emoji, 'note' => $note, 'happened_on' => now()->subDays($days)]);
        }

        foreach ([['regina', 'Muñeca', '🪆', 300, true], ['regina', 'Plumones', '🖍️', 120, false], ['regina', 'Bicicleta', '🚲', 2400, false], ['andres', 'Dinosaurio', '🦖', 180, true]] as [$child, $name, $emoji, $price, $main]) {
            PiggyWish::query()->create(['child' => $child, 'name' => $name, 'emoji' => $emoji, 'price' => $price, 'is_main' => $main]);
        }
    }

    private function wallet(): void
    {
        WalletDocument::query()->delete();

        $documents = [
            ['passport', 'alfonso', ['number' => 'X00000001', 'expires_on' => now()->addYears(6)->toDateString(), 'issued_on' => now()->subYears(4)->toDateString(), 'name' => 'Nombre De Ejemplo', 'birth_date' => '1980-01-01', 'nationality' => 'Mexicana', 'authority' => 'Guadalajara']],
            ['visa', 'alfonso', ['number' => 'Z0000001', 'expires_on' => now()->addMonths(10)->toDateString(), 'issued_on' => now()->subMonths(110)->toDateString(), 'issuing_post' => 'Guadalajara', 'control_number' => '20200000000001', 'passport_number' => 'X00000001', 'entries' => 'M', 'class' => 'B1/B2', 'name' => 'Nombre De Ejemplo']],
            ['ine', 'alfonso', ['elector_key' => 'EJEMPL80010114H100', 'expires_on' => now()->addYears(3)->endOfYear()->toDateString(), 'cic' => '000000001', 'section' => '0001']],
            ['curp', 'alfonso', ['curp' => 'EEEE800101HJCXXX09', 'name' => 'ALFONSO EJEMPLO EJEMPLO', 'registered_in' => 'Jalisco']],
            ['birth', 'alfonso', ['act_number' => '00001', 'registered_in' => 'Jalisco']],
            ['marriage', 'family', ['act_number' => '00002', 'regime' => 'Sociedad conyugal']],
            ['license', 'alfonso', ['number' => 'L0000001', 'expires_on' => now()->addDays(20)->toDateString(), 'class' => 'Automovilista']],
            ['passport', 'saida', ['number' => 'X00000002', 'expires_on' => now()->addMonths(5)->toDateString()]],
            ['visa', 'saida', ['number' => 'Z0000002', 'expires_on' => now()->subDays(12)->toDateString()]],
            ['ine', 'saida', []],
            ['passport', 'regina', ['number' => 'X00000003', 'expires_on' => now()->addYears(2)->toDateString(), 'birth_date' => '2001-01-01']],
            ['passport', 'andres', []],
        ];

        foreach ($documents as [$kind, $holder, $fields]) {
            WalletDocument::query()->create(['kind' => $kind, 'holder' => $holder, 'details' => ['fields' => $fields, 'extras' => []]]);
        }
    }

    private function boxes(): void
    {
        $boxes = [
            ['Navidad', '🎄', 'Bodega', ['Esferas rojas' => 24, 'Serie de luces' => 3, 'Nacimiento' => 1, 'Corona de la puerta' => 1]],
            ['Herramientas', '🧰', 'Cuarto de lavado', ['Taladro' => 1, 'Desarmadores' => 6, 'Cinta métrica' => 1, 'Nivel' => 1, 'Brocas' => 12]],
            ['Cables y cargadores', '🔌', 'Clóset del pasillo', ['HDMI' => 4, 'Cargador USB-C' => 3, 'Extensión' => 2]],
            ['Ropa de bebé', '🧸', 'Clóset de arriba', ['Cobijas' => 5, 'Zapatitos' => 2]],
            ['Campamento', '🏕️', 'Bodega', ['Casa de campaña' => 1, 'Sleeping bags' => 4, 'Lámpara' => 2, 'Estufa' => 1]],
            ['Papeles importantes', '📁', null, []],
        ];

        foreach ($boxes as [$name, $emoji, $location, $items]) {
            $box = Box::create(['name' => $name, 'emoji' => $emoji, 'location' => $location]);

            foreach ($items as $item => $quantity) {
                $box->items()->create(['name' => $item, 'quantity' => $quantity]);
            }
        }
    }

    private function chats(User $alfonso): void
    {
        $threads = [
            ['Fin de semana en Oaxaca', '¿Qué hacemos tres días en Oaxaca con niños?', "Tres días alcanzan muy bien:\n\n1. **Centro**: Santo Domingo, el Zócalo y el mercado 20 de Noviembre.\n2. **Hierve el Agua**: sal temprano, a las 7.\n3. **Monte Albán** en la mañana y taller de alebrijes en la tarde.\n\n¿Quieres que te arme los horarios?"],
            ['Cena con lo que hay', 'Tengo pollo, calabaza y elote, ¿qué hago?', 'Un **guisado de calabacitas con pollo**: dora el pollo, agrega elote y calabaza, y termina con queso fresco. Queda en 25 minutos.'],
            ['Script de respaldo', 'Hazme un script de bash que respalde una carpeta', "Este comprime la carpeta con la fecha:\n\n```bash\n#!/usr/bin/env bash\nset -euo pipefail\n\norigen=\"\${1:?Falta la carpeta}\"\ndestino=\"\$HOME/Respaldos\"\n\nmkdir -p \"\$destino\"\ntar -czf \"\$destino/\$(basename \"\$origen\")-\$(date +%F).tar.gz\" \"\$origen\"\n```\n\nÚsalo con `./respaldo.sh ~/Documentos`."],
        ];

        foreach ($threads as $index => [$title, $question, $answer]) {
            $chat = Chat::create(['user_id' => $alfonso->id, 'title' => $title, 'last_message_at' => now()->subDays($index)->subHour()]);

            HomeMessage::factory()->create(['user_id' => $alfonso->id, 'chat_id' => $chat->id, 'content' => $question]);
            HomeMessage::factory()->assistant()->create(['user_id' => $alfonso->id, 'chat_id' => $chat->id, 'content' => $answer]);
        }
    }

    private function translations(User $alfonso): void
    {
        $translator = Assistant::where('slug', 'translator')->firstOrFail();

        $conversation = Conversation::create(['user_id' => $alfonso->id, 'assistant_id' => $translator->id, 'title' => '¿Me puedes mandar el reporte cuando tengas chance?']);
        $conversation->messages()->create(['role' => 'user', 'status' => 'completed', 'content' => '¿Me puedes mandar el reporte cuando tengas chance?']);
        $conversation->messages()->create(['role' => 'assistant', 'status' => 'completed', 'content' => "```\nCan you send me the report when you get a chance?\n```"]);
    }
}
