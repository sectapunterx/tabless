.pragma library

// Starter content for the Docs view, in the language the profile starts in.
//
// It used to be hardcoded in DocsView.qml in English only, so a Russian
// profile opened on a catalogue of English descriptions. It is seeded once,
// on a profile's first visit, and belongs to the user from then on — which is
// why it is chosen by language at that moment and never re-translated.
//
// `accents` are the four event-type colours from Theme, which a .pragma
// library cannot read itself.

function sections(lang, accents) {
    return lang === "ru" ? [
    {
        "id": "web-standards",
        "title": "Веб- и API-стандарты",
        "subtitle": "Внешние — HTTP, HTML, ECMAScript, доступность, безопасность",
        "accent": accents[0],
        "customFields": [],
        "items": [
            {
                "ref": "RFC 9110",
                "pinned": true,
                "title": "Семантика HTTP",
                "desc": "Основа HTTP — методы, коды ответа, заголовки, условные и диапазонные запросы, кеширование.",
                "url": "https://www.rfc-editor.org/rfc/rfc9110",
                "source": "IETF",
                "version": "2022",
                "updated": ""
            },
            {
                "ref": "RFC 8259",
                "title": "Формат обмена данными JSON",
                "desc": "Грамматика JSON — объекты, массивы, числа, экранирование строк, совместимость.",
                "url": "https://www.rfc-editor.org/rfc/rfc8259",
                "source": "IETF",
                "version": "2017",
                "updated": ""
            },
            {
                "ref": "RFC 6749",
                "pinned": true,
                "title": "Фреймворк авторизации OAuth 2.0",
                "desc": "Типы грантов, токены, обновление, редиректы, вопросы безопасности.",
                "url": "https://www.rfc-editor.org/rfc/rfc6749",
                "source": "IETF",
                "version": "2012",
                "updated": ""
            },
            {
                "ref": "HTML LS",
                "title": "Живой стандарт HTML",
                "desc": "HTML от WHATWG — элементы, семантика, формы, интерфейсы DOM, правила разбора.",
                "url": "https://html.spec.whatwg.org/",
                "source": "WHATWG",
                "version": "living",
                "updated": ""
            },
            {
                "ref": "ECMA-262",
                "title": "Спецификация языка ECMAScript",
                "desc": "Язык JavaScript — грамматика, семантика, встроенные объекты, модули.",
                "url": "https://tc39.es/ecma262/",
                "source": "TC39",
                "version": "ES2024",
                "updated": ""
            },
            {
                "ref": "MDN",
                "title": "MDN Web Docs",
                "desc": "Справочник по HTML, CSS, JS и Web API — документация на каждый день.",
                "url": "https://developer.mozilla.org/",
                "source": "developer.mozilla.org",
                "version": "",
                "updated": ""
            },
            {
                "ref": "OpenAPI 3.1",
                "pinned": true,
                "title": "Спецификация OpenAPI",
                "desc": "Описание REST API без привязки к языку — пути, схемы, схемы безопасности.",
                "url": "https://spec.openapis.org/oas/latest.html",
                "source": "OpenAPI",
                "version": "v3.1.0",
                "updated": ""
            },
            {
                "ref": "SemVer",
                "title": "Семантическое версионирование 2.0.0",
                "desc": "Правила MAJOR.MINOR.PATCH — ломающие изменения, пререлизы, метаданные сборки.",
                "url": "https://semver.org/",
                "source": "semver.org",
                "version": "v2.0.0",
                "updated": ""
            },
            {
                "ref": "WCAG 2.2",
                "title": "Руководство по доступности веб-контента",
                "desc": "Воспринимаемость, управляемость, понятность, надёжность — критерии A/AA/AAA.",
                "url": "https://www.w3.org/TR/WCAG22/",
                "source": "W3C",
                "version": "v2.2",
                "updated": ""
            },
            {
                "ref": "OWASP Top 10",
                "title": "OWASP Top 10: риски веб-приложений",
                "desc": "Самые критичные риски безопасности — инъекции, сломанная аутентификация, SSRF и др.",
                "url": "https://owasp.org/www-project-top-ten/",
                "source": "owasp.org",
                "version": "2021",
                "updated": ""
            }
        ]
    },
    {
        "id": "reference",
        "title": "Языки и бэкенд",
        "subtitle": "Языки, базы данных, контейнеры, инфраструктура",
        "accent": accents[2],
        "customFields": [],
        "items": [
            {
                "ref": "TS Handbook",
                "title": "Руководство по TypeScript",
                "desc": "Типы, дженерики, сужение типов, утилитарные типы, модули и конфигурация.",
                "url": "https://www.typescriptlang.org/docs/handbook/intro.html",
                "source": "typescriptlang.org",
                "version": "",
                "updated": ""
            },
            {
                "ref": "Python Docs",
                "title": "Документация Python",
                "desc": "Справочник по языку и стандартной библиотеке — основной справочник на каждый день.",
                "url": "https://docs.python.org/3/",
                "source": "docs.python.org",
                "version": "3.x",
                "updated": ""
            },
            {
                "ref": "PostgreSQL",
                "title": "Документация PostgreSQL",
                "desc": "Справочник SQL, индексы, EXPLAIN, транзакции, JSONB, репликация.",
                "url": "https://www.postgresql.org/docs/current/",
                "source": "postgresql.org",
                "version": "",
                "updated": ""
            },
            {
                "ref": "Redis",
                "title": "Документация Redis",
                "desc": "Типы данных, персистентность, pub/sub, истечение ключей, кластер и уведомления keyspace.",
                "url": "https://redis.io/docs/latest/",
                "source": "redis.io",
                "version": "",
                "updated": ""
            },
            {
                "ref": "Docker",
                "title": "Документация Docker",
                "desc": "Справочник Dockerfile, многоэтапные сборки, compose, сеть, тома.",
                "url": "https://docs.docker.com/",
                "source": "docs.docker.com",
                "version": "",
                "updated": ""
            },
            {
                "ref": "Kubernetes",
                "title": "Документация Kubernetes",
                "desc": "Поды, деплойменты, сервисы, config map, пробы, лимиты ресурсов.",
                "url": "https://kubernetes.io/docs/home/",
                "source": "kubernetes.io",
                "version": "",
                "updated": ""
            }
        ]
    },
    {
        "id": "tools",
        "title": "Инструменты и отладка",
        "subtitle": "Профилирование, трассировка, санитайзеры, анализ трафика",
        "accent": accents[3],
        "customFields": [],
        "items": [
            {
                "ref": "git",
                "title": "Справочник Git",
                "desc": "Полный справочник команд — rebase, bisect, reflog, worktree, хуки.",
                "url": "https://git-scm.com/docs",
                "source": "git-scm.com",
                "version": "",
                "updated": ""
            },
            {
                "ref": "curl",
                "title": "Документация curl / libcurl",
                "desc": "Отладка HTTP из командной строки — заголовки, авторизация, TLS, тайминги, повторы.",
                "url": "https://curl.se/docs/",
                "source": "curl.se",
                "version": "",
                "updated": ""
            },
            {
                "ref": "perf",
                "title": "Linux perf",
                "desc": "Сэмплирующий профилировщик, аппаратные счётчики, работа с FlameGraph.",
                "url": "https://perf.wiki.kernel.org/index.php/Main_Page",
                "source": "kernel.org",
                "version": "",
                "updated": ""
            },
            {
                "ref": "ASan",
                "title": "AddressSanitizer",
                "desc": "Ошибки памяти во время выполнения — выход за границы, use-after-free. -fsanitize=address.",
                "url": "https://clang.llvm.org/docs/AddressSanitizer.html",
                "source": "clang.llvm",
                "version": "",
                "updated": ""
            },
            {
                "ref": "Wireshark",
                "title": "Wireshark",
                "desc": "Захват и анализ пакетов — HTTP/TLS, gRPC, follow stream, фильтры отображения.",
                "url": "https://www.wireshark.org/docs/",
                "source": "wireshark.org",
                "version": "",
                "updated": ""
            },
            {
                "ref": "valgrind",
                "title": "Valgrind",
                "desc": "Memcheck, helgrind, callgrind — медленно, но точно ловит ошибки памяти и гонки.",
                "url": "https://valgrind.org/docs/manual/manual.html",
                "source": "valgrind.org",
                "version": "",
                "updated": ""
            }
        ]
    }
] : [
    {
        "id": "web-standards",
        "title": "Web & API Standards",
        "subtitle": "External — HTTP, HTML, ECMAScript, accessibility, security",
        "accent": accents[0],
        "customFields": [],
        "items": [
            {
                "ref": "RFC 9110",
                "pinned": true,
                "title": "HTTP Semantics",
                "desc": "Core HTTP — methods, status codes, headers, conditional & range requests, caching.",
                "url": "https://www.rfc-editor.org/rfc/rfc9110",
                "source": "IETF",
                "version": "2022",
                "updated": ""
            },
            {
                "ref": "RFC 8259",
                "title": "The JSON Data Interchange Format",
                "desc": "JSON grammar — objects, arrays, numbers, string escaping, interoperability notes.",
                "url": "https://www.rfc-editor.org/rfc/rfc8259",
                "source": "IETF",
                "version": "2017",
                "updated": ""
            },
            {
                "ref": "RFC 6749",
                "pinned": true,
                "title": "OAuth 2.0 Authorization Framework",
                "desc": "Grant types, tokens, refresh flow, redirect handling, security considerations.",
                "url": "https://www.rfc-editor.org/rfc/rfc6749",
                "source": "IETF",
                "version": "2012",
                "updated": ""
            },
            {
                "ref": "HTML LS",
                "title": "HTML Living Standard",
                "desc": "WHATWG HTML — elements, semantics, forms, DOM interfaces, parsing rules.",
                "url": "https://html.spec.whatwg.org/",
                "source": "WHATWG",
                "version": "living",
                "updated": ""
            },
            {
                "ref": "ECMA-262",
                "title": "ECMAScript Language Specification",
                "desc": "The JavaScript language — grammar, semantics, built-ins, modules.",
                "url": "https://tc39.es/ecma262/",
                "source": "TC39",
                "version": "ES2024",
                "updated": ""
            },
            {
                "ref": "MDN",
                "title": "MDN Web Docs",
                "desc": "Reference for HTML, CSS, JS and Web APIs — the daily-driver docs.",
                "url": "https://developer.mozilla.org/",
                "source": "developer.mozilla.org",
                "version": "",
                "updated": ""
            },
            {
                "ref": "OpenAPI 3.1",
                "pinned": true,
                "title": "OpenAPI Specification",
                "desc": "Language-agnostic REST API description — paths, schemas, security schemes.",
                "url": "https://spec.openapis.org/oas/latest.html",
                "source": "OpenAPI",
                "version": "v3.1.0",
                "updated": ""
            },
            {
                "ref": "SemVer",
                "title": "Semantic Versioning 2.0.0",
                "desc": "MAJOR.MINOR.PATCH rules — breaking changes, pre-release & build metadata.",
                "url": "https://semver.org/",
                "source": "semver.org",
                "version": "v2.0.0",
                "updated": ""
            },
            {
                "ref": "WCAG 2.2",
                "title": "Web Content Accessibility Guidelines",
                "desc": "Perceivable / operable / understandable / robust — A/AA/AAA success criteria.",
                "url": "https://www.w3.org/TR/WCAG22/",
                "source": "W3C",
                "version": "v2.2",
                "updated": ""
            },
            {
                "ref": "OWASP Top 10",
                "title": "OWASP Top 10 Web Risks",
                "desc": "Most critical web app security risks — injection, broken auth, SSRF, etc.",
                "url": "https://owasp.org/www-project-top-ten/",
                "source": "owasp.org",
                "version": "2021",
                "updated": ""
            }
        ]
    },
    {
        "id": "reference",
        "title": "Language & Backend Reference",
        "subtitle": "Languages, databases, containers, infra",
        "accent": accents[2],
        "customFields": [],
        "items": [
            {
                "ref": "TS Handbook",
                "title": "TypeScript Handbook",
                "desc": "Types, generics, narrowing, utility types, module & config reference.",
                "url": "https://www.typescriptlang.org/docs/handbook/intro.html",
                "source": "typescriptlang.org",
                "version": "",
                "updated": ""
            },
            {
                "ref": "Python Docs",
                "title": "Python Documentation",
                "desc": "Language reference and standard library — the canonical daily reference.",
                "url": "https://docs.python.org/3/",
                "source": "docs.python.org",
                "version": "3.x",
                "updated": ""
            },
            {
                "ref": "PostgreSQL",
                "title": "PostgreSQL Documentation",
                "desc": "SQL reference, indexing, EXPLAIN, transactions, JSONB, replication.",
                "url": "https://www.postgresql.org/docs/current/",
                "source": "postgresql.org",
                "version": "",
                "updated": ""
            },
            {
                "ref": "Redis",
                "title": "Redis Documentation",
                "desc": "Data types, persistence, pub/sub, expiration, cluster & keyspace notifications.",
                "url": "https://redis.io/docs/latest/",
                "source": "redis.io",
                "version": "",
                "updated": ""
            },
            {
                "ref": "Docker",
                "title": "Docker Documentation",
                "desc": "Dockerfile reference, multi-stage builds, compose, networking, volumes.",
                "url": "https://docs.docker.com/",
                "source": "docs.docker.com",
                "version": "",
                "updated": ""
            },
            {
                "ref": "Kubernetes",
                "title": "Kubernetes Documentation",
                "desc": "Pods, deployments, services, config maps, probes, resource limits.",
                "url": "https://kubernetes.io/docs/home/",
                "source": "kubernetes.io",
                "version": "",
                "updated": ""
            }
        ]
    },
    {
        "id": "tools",
        "title": "Tools & Debug",
        "subtitle": "Profiling, tracing, sanitizers, packet analysis",
        "accent": accents[3],
        "customFields": [],
        "items": [
            {
                "ref": "git",
                "title": "Git Reference Manual",
                "desc": "Full command reference — rebase, bisect, reflog, worktrees, hooks.",
                "url": "https://git-scm.com/docs",
                "source": "git-scm.com",
                "version": "",
                "updated": ""
            },
            {
                "ref": "curl",
                "title": "curl / libcurl Docs",
                "desc": "HTTP debugging from the shell — headers, auth, TLS, timing, retries.",
                "url": "https://curl.se/docs/",
                "source": "curl.se",
                "version": "",
                "updated": ""
            },
            {
                "ref": "perf",
                "title": "Linux perf",
                "desc": "Sampling profiler, hardware counters, FlameGraph workflow.",
                "url": "https://perf.wiki.kernel.org/index.php/Main_Page",
                "source": "kernel.org",
                "version": "",
                "updated": ""
            },
            {
                "ref": "ASan",
                "title": "AddressSanitizer",
                "desc": "Runtime memory bugs — out-of-bounds, use-after-free. -fsanitize=address.",
                "url": "https://clang.llvm.org/docs/AddressSanitizer.html",
                "source": "clang.llvm",
                "version": "",
                "updated": ""
            },
            {
                "ref": "Wireshark",
                "title": "Wireshark",
                "desc": "Packet capture & analysis — HTTP/TLS, gRPC, follow-stream, display filters.",
                "url": "https://www.wireshark.org/docs/",
                "source": "wireshark.org",
                "version": "",
                "updated": ""
            },
            {
                "ref": "valgrind",
                "title": "Valgrind",
                "desc": "Memcheck, helgrind, callgrind — slow but precise memory & race detection.",
                "url": "https://valgrind.org/docs/manual/manual.html",
                "source": "valgrind.org",
                "version": "",
                "updated": ""
            }
        ]
    }
];
}

// One snippet, as on the Knowledge sheet (DG-073): a starter list of five
// pushed the notes below the fold.
function snippets(lang) {
    const ru = lang === "ru";
    return [
    {
        "title": ru ? "Поднять локальный стенд" : "Start the local stack",
        "lang": "sh",
        "tags": [
            "dev",
            "docker"
        ],
        "code": ru ? "# Сборка и запуск всего стенда\ndocker compose up -d --build\n\n# Логи сервиса\ndocker compose logs -f api\n\n# Остановить и убрать тома\ndocker compose down -v"
                   : "# Build and start the whole stack\ndocker compose up -d --build\n\n# Follow a service's logs\ndocker compose logs -f api\n\n# Stop and drop the volumes\ndocker compose down -v"
    }
    ];
}

// No fabricated contacts: the Contacts tab reads real people from
// AppController.people (preserving Mattermost handles) plus any contacts the
// user explicitly adds.
function contacts(_lang) {
    return [];
}
