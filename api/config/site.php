<?php

return [
    'site_url' => env('FRONT_URL', 'https://www.alfonsobries.com'),
    'secret_prefix' => env('SECRET_PREFIX', false),
    // The family app's URL scheme, for links that hand off to the app.
    'app_scheme' => env('APP_SCHEME', 'alfonsobries'),
    // Host printed into box QR labels. Labels are permanent, so this never
    // follows the request host and must keep serving /b/{token} forever.
    'labels_url' => env('LABELS_URL', 'https://api.alfonsobries.com'),

    // Names what a box item photo shows. The fastest vision model, since the
    // person is waiting on the form for the suggestion.
    'box_item_describer' => [
        'provider' => env('BOX_DESCRIBER_PROVIDER', 'anthropic'),
        'model' => env('BOX_DESCRIBER_MODEL', 'claude-haiku-5-5'),
    ],
    // Names each chat after its first exchange. Runs on every new chat, so the
    // cheapest model that writes a decent title.
    'chat_titler' => [
        'provider' => env('CHAT_TITLER_PROVIDER', 'anthropic'),
        'model' => env('CHAT_TITLER_MODEL', 'claude-haiku-5-5'),
    ],
    'expireCacheKey' => 'frontend-expired',
    'expireResumeKey' => 'resume-expired',
    'admin' => [
        'name' => env('ADMIN_NAME'),
        'email' => env('ADMIN_EMAIL'),
        'password' => env('ADMIN_PASSWORD'),
    ],
    // Apple subs of the two people who use the app, so the code can tell them
    // apart once signed in. Empty in public/dev environments.
    'family' => [
        'alfonso_apple_id' => env('ALFONSO_APPLE_ID'),
        'saida_apple_id' => env('SAIDA_APPLE_ID'),
    ],
    // Defaults for chat assistants; an Assistant record can override both,
    // and the runtime-selected model (App\AI\ModelCatalog) wins otherwise.
    'chat' => [
        'provider' => env('AI_CHAT_PROVIDER', 'openai'),
        'model' => env('AI_CHAT_MODEL', 'gpt-5.1'),
        'default_model' => env('AI_CHAT_DEFAULT_MODEL', 'gpt-5-1'),
        /*
         * The chat models selectable from the app settings (Alfonso only) —
         * only the relevant ones, not every model that exists. `price` is a
         * rough blended USD per million tokens and only drives the ordering;
         * `cost` and `blurb` are the human-readable comparison.
         */
        'models' => [
            'gpt-5-4-mini' => [
                'provider' => 'openai',
                'model' => 'gpt-5.4-mini',
                'label' => 'GPT-5.4 mini',
                'price' => 1,
                'cost' => '$',
                'blurb' => 'El más barato y rápido. Alcanza para traducir y preguntas del día a día.',
                'recommended' => true,
            ],
            'claude-haiku-5-5' => [
                'provider' => 'anthropic',
                'model' => 'claude-haiku-5-5',
                'label' => 'Claude Haiku 5.5',
                'price' => 2,
                'cost' => '$',
                'blurb' => 'El Claude rápido: barato y escribe bonito.',
                'recommended' => false,
            ],
            'gpt-5-1' => [
                'provider' => 'openai',
                'model' => 'gpt-5.1',
                'label' => 'GPT-5.1',
                'price' => 6,
                'cost' => '$$',
                'blurb' => 'El de siempre: más listo, un poco más lento y caro.',
                'recommended' => false,
            ],
            'claude-sonnet-5-5' => [
                'provider' => 'anthropic',
                'model' => 'claude-sonnet-5-5',
                'label' => 'Claude Sonnet 5.5',
                'price' => 12,
                'cost' => '$$$',
                'blurb' => 'El que mejor escribe y el más caro. Casi nunca hace falta.',
                'recommended' => false,
            ],
        ],
    ],
    'node_binary' => env('NODE_BINARY', '/usr/local/bin/node'),
    'npm_binary' => env('NPM_BINARY', '/usr/local/bin/npm'),
];
