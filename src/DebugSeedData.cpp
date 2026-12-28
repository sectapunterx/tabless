#include "DebugSeedData.h"
#include "SampleData.h"

#include <QColor>
#include <QDateTime>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QTime>

namespace {

using DebugSeedData::Lang;
using DebugSeedData::Payload;
using DebugSeedData::Scale;

QString pick(Lang lang, const char* en, const char* ru) {
  return QString::fromUtf8(lang == Lang::Ru ? ru : en);
}

void addSession(Task& t, const QDateTime& start, int minutes) {
  TimerSession s;
  s.id = t.id.toLower() + QStringLiteral("-s") + QString::number(t.local.sessions.size() + 1);
  s.start = start;
  s.end = start.addSecs(60LL * minutes);
  t.local.sessions.append(s);
  t.trackedSeconds += 60 * minutes;
}

void addCheck(Task& t, const QString& text, bool done) {
  LocalCheckItem c;
  c.id = t.id.toLower() + QStringLiteral("-ck") + QString::number(t.local.checklist.size() + 1);
  c.text = text;
  c.done = done;
  t.local.checklist.append(c);
}

void addLabel(Task& t, const char* id, const char* color = "") {
  t.labels.append(Label{.id = QString::fromLatin1(id), .color = QString::fromLatin1(color)});
}

Task makeTask(int num, const QString& title, const QString& desc, const char* pri, const char* status) {
  Task t;
  t.id = QStringLiteral("DBG-%1").arg(num);
  t.title = title;
  t.desc = desc;
  t.priority = QString::fromLatin1(pri);
  t.status = QString::fromLatin1(status);
  t.rank = static_cast<double>(num * 10);
  return t;
}

CalEvent makeEvent(const QString& id,
                   const QString& title,
                   const char* type,
                   const QDate& day,
                   double start,
                   double end,
                   const QString& attendees = {},
                   const QString& taskId = {}) {
  CalEvent e;
  e.id = id;
  e.title = title;
  e.type = QString::fromLatin1(type);
  e.date = day;
  e.start = start;
  e.end = end;
  e.attendees = attendees;
  e.taskId = taskId;
  e.profileId = QStringLiteral("tabless-debug");
  return e;
}

Person makePerson(const QString& id,
                  const QString& name,
                  const QString& role,
                  const QString& question,
                  const char* state,
                  const char* color,
                  const QDateTime& stateAt) {
  Person p;
  p.id = id;
  p.name = name;
  p.role = role;
  p.question = question;
  p.state = QString::fromLatin1(state);
  p.color = QColor(QString::fromLatin1(color));
  p.stateAt = stateAt;
  return p;
}

Note makeNote(const QString& id, const QString& title, const QString& folder, const QString& body, bool pinned, const QDateTime& when) {
  Note n;
  n.id = id;
  n.title = title;
  n.folder = folder;
  n.body = body;
  n.pinned = pinned;
  n.created = when;
  n.updated = when;
  return n;
}

QString buildDocsJson(Lang lang, bool heavy) {
  QJsonArray sections;
  QJsonArray links;
  auto addLink = [&](const QString& title, const QString& url) {
    links.append(QJsonObject{{QStringLiteral("title"), title}, {QStringLiteral("url"), url}});
  };
  addLink(pick(lang, "Debug API Playground", "Песочница API (Debug)"), QStringLiteral("https://example.local/api"));
  addLink(pick(lang, "Local Tracing Dashboard", "Локальный трейсинг"), QStringLiteral("https://example.local/traces"));
  if(heavy) {
    for(int i = 1; i <= 10; ++i) {
      addLink(pick(lang, "Service Docs ", "Документация сервиса ") + QString::number(i),
              QStringLiteral("https://example.local/svc/%1").arg(i));
    }
  }
  sections.append(QJsonObject{{QStringLiteral("id"), QStringLiteral("dbg-links")},
                              {QStringLiteral("title"), pick(lang, "Debug links", "Ссылки Debug")},
                              {QStringLiteral("items"), links}});

  QJsonArray snippets;
  snippets.append(QJsonObject{{QStringLiteral("title"), QStringLiteral("tabless log")},
                              {QStringLiteral("code"), QStringLiteral("tabless log \"checked token refresh cache\"")}});
  snippets.append(QJsonObject{{QStringLiteral("title"), QStringLiteral("git merge-base")},
                              {QStringLiteral("code"), QStringLiteral("git diff $(git merge-base HEAD main)")}});
  if(heavy) {
    for(int i = 1; i <= 6; ++i) {
      snippets.append(QJsonObject{{QStringLiteral("title"), QStringLiteral("dbg-snippet-%1").arg(i)},
                                  {QStringLiteral("code"), QStringLiteral("curl -sS https://example.local/health/%1 | jq .").arg(i)}});
    }
  }

  return QString::fromUtf8(QJsonDocument(QJsonObject{{QStringLiteral("sections"), sections},
                                                     {QStringLiteral("snippets"), snippets},
                                                     {QStringLiteral("contacts"), QJsonArray{}}})
                               .toJson(QJsonDocument::Compact));
}

QString buildHeavyMarkdown(Lang lang) {
  QString out;
  out.reserve(32000);
  out += pick(lang, "# Architecture Stress-Test Specification\n\n", "# Нагрузочная спецификация архитектуры\n\n");
  out += pick(lang,
              "Synthetic 500+ line Markdown document for testing Live Preview, scrolling, and search speed.\n\n",
              "Синтетический Markdown-документ (500+ строк) для проверки Live Preview, скролла и поиска.\n\n");
  for(int s = 1; s <= 25; ++s) {
    out += QStringLiteral("## %1. %2 %3\n\n").arg(s).arg(pick(lang, "Subsystem", "Подсистема")).arg(s);
    out += pick(lang,
                "Notes linked to #DBG-2 and #DBG-4 with `inline_code`, **bold**, and *emphasis* for highlighter checks.\n\n",
                "Заметки со ссылками на #DBG-2 и #DBG-4, `inline_code`, **жирным** и *курсивом* для проверки подсветки.\n\n");
    out += QStringLiteral("- [x] %1 %2.1\n- [ ] %1 %2.2\n- [ ] %1 %2.3\n\n")
               .arg(pick(lang, "Verify benchmark scenario", "Проверить бенчмарк-сценарий"))
               .arg(s);
    out += QStringLiteral(
               "```cpp\n"
               "// Subsystem %1 benchmark probe\n"
               "int processBatch_%1(int items) {\n"
               "  int total = 0;\n"
               "  for (int i = 0; i < items; ++i) total += (i * 31) %% 97;\n"
               "  return total;\n"
               "}\n"
               "```\n\n")
               .arg(s);
    out += QStringLiteral(
               "| Metric | Target | Observed |\n"
               "| --- | ---: | ---: |\n"
               "| Latency p50 | 4 ms | %1 ms |\n"
               "| Latency p99 | 16 ms | %2 ms |\n\n")
               .arg(2 + (s % 5))
               .arg(8 + (s % 7));
  }
  return out;
}

void buildLight(Payload& out, const QDate& today, Lang lang) {
  const QDateTime now(today, QTime(11, 0));

  // People (3)
  out.people.append(makePerson(QStringLiteral("dbg-p1"),
                               pick(lang, "Elena Orlova", "Елена Орлова"),
                               QStringLiteral("Backend Lead"),
                               pick(lang, "Confirm staging JWT TTL", "Подтвердить TTL JWT на стейдже"),
                               "pinged",
                               "#5aa9e6",
                               now.addDays(-2)));
  out.people.append(makePerson(QStringLiteral("dbg-p2"),
                               pick(lang, "Max Petrov", "Максим Петров"),
                               QStringLiteral("DevOps"),
                               pick(lang, "Postgres port forwarding rule", "Правило проброса порта Postgres"),
                               "todo",
                               "#a855f7",
                               now.addDays(-1)));
  out.people.append(makePerson(QStringLiteral("dbg-p3"),
                               pick(lang, "Dina Volkova", "Дина Волкова"),
                               QStringLiteral("QA"),
                               pick(lang, "Smoke checklist sign-off", "Апрув смоук-чеклиста"),
                               "idle",
                               "#6ec18a",
                               now.addDays(-4)));

  // Tasks (8)
  {
    Task t = makeTask(1,
                      pick(lang, "Fix expired session retry loop", "Починить цикл повторов истёкшей сессии"),
                      pick(lang, "Reproduced on staging after token rotation.", "Воспроизведено на стейдже после ротации токена."),
                      "P0",
                      "todo");
    t.dueAt = QDateTime(today.addDays(-1), QTime(18, 0));
    t.dueHasTime = true;
    t.estimateMinutes = 60;
    t.statusChangedAt = now.addDays(-2);
    addLabel(t, "bug");
    addLabel(t, "auth");
    out.tasks.append(t);
  }
  {
    Task t = makeTask(2,
                      pick(lang, "Ship cache warmup metrics", "Добавить метрики прогрева кэша"),
                      pick(lang, "Emit p50/p95 histograms on startup.", "Писать гистограммы p50/p95 при старте."),
                      "P1",
                      "prog");
    t.scheduledAt = QDateTime(today, QTime(13, 0));
    t.scheduledHasTime = true;
    t.dueAt = QDateTime(today, QTime(19, 0));
    t.dueHasTime = false;
    t.estimateMinutes = 90;
    t.branch = QStringLiteral("feat/DBG-2-cache-metrics");
    t.statusChangedAt = now.addSecs(-7200);
    addCheck(t, pick(lang, "Add counter definitions", "Добавить счётчики"), true);
    addCheck(t, pick(lang, "Wire Prometheus exporter", "Подключить экспортёр"), false);
    addLabel(t, "perf");
    addSession(t, now.addSecs(-3600), 42);
    out.tasks.append(t);
  }
  {
    Task t = makeTask(3,
                      pick(lang, "Audit retry backoff jitter", "Проверить jitter в backoff"),
                      pick(lang, "Ensure exponential backoff caps at 30s.", "Убедиться, что лимит backoff 30с."),
                      "P2",
                      "backlog");
    t.estimateMinutes = 45;
    t.statusChangedAt = now.addDays(-5);
    addLabel(t, "reliability");
    out.tasks.append(t);
  }
  {
    Task t = makeTask(4,
                      pick(lang, "Refresh token rotation tests", "Тесты ротации refresh-токенов"),
                      pick(lang, "Unit tests for concurrent refresh requests.", "Юнит-тесты конкурентного refresh."),
                      "P1",
                      "review");
    t.branch = QStringLiteral("feat/DBG-4-auth-refresh");
    t.estimateMinutes = 60;
    t.statusChangedAt = now.addDays(-1);
    addSession(t, now.addDays(-1), 55);
    addLabel(t, "auth");
    out.tasks.append(t);
  }
  {
    Task t = makeTask(5,
                      pick(lang, "Migrate local Postgres fixture", "Обновить локальную фикстуру Postgres"),
                      pick(lang, "Waiting on port rule from DevOps.", "Ждём правило порта от DevOps."),
                      "P1",
                      "blocked");
    t.estimateMinutes = 30;
    t.statusChangedAt = now.addDays(-3);
    addLabel(t, "infra");
    out.tasks.append(t);
    out.waitingOn.append(WaitingOn{.taskId = t.id, .personId = QStringLiteral("dbg-p2"), .since = now.addDays(-2), .remindedAt = {}});
  }
  // 3 completed tasks across recent days for Recap / Retro / Cycle Time.
  const int doneDays[] = {1, 4, 11};
  const int doneEst[] = {60, 120, 45};
  const int doneAct[] = {50, 145, 40};
  const char* doneEn[] = {"Trim redundant JSON parses", "Document webhook retries", "Pin CI cache key"};
  const char* doneRu[] = {"Убрать лишние JSON.parse", "Описать ретраи вебхуков", "Зафиксировать ключ кэша CI"};
  for(int i = 0; i < 3; ++i) {
    Task t = makeTask(6 + i, pick(lang, doneEn[i], doneRu[i]), {}, i == 0 ? "P1" : "P2", "done");
    t.estimateMinutes = doneEst[i];
    t.statusChangedAt = QDateTime(today.addDays(-doneDays[i]), QTime(17, 0));
    addSession(t, QDateTime(today.addDays(-doneDays[i]), QTime(14, 0)), doneAct[i]);
    addLabel(t, i == 0 ? "perf" : "docs");
    out.tasks.append(t);
  }

  // Events (3)
  out.events.append(makeEvent(QStringLiteral("dbg-ev-1"),
                              pick(lang, "Debug Standup", "Debug-стендап"),
                              "standup",
                              today,
                              10.0,
                              10.5,
                              pick(lang, "Elena, Max", "Елена, Максим")));
  out.events.append(makeEvent(QStringLiteral("dbg-ev-2"),
                              pick(lang, "Focus: cache metrics", "Фокус: метрики кэша"),
                              "focus",
                              today,
                              13.0,
                              14.5,
                              {},
                              QStringLiteral("DBG-2")));
  out.events.append(makeEvent(QStringLiteral("dbg-ev-3"),
                              pick(lang, "1:1 with Elena", "1:1 с Еленой"),
                              "oneone",
                              today.addDays(1),
                              15.0,
                              15.5,
                              pick(lang, "Elena Orlova", "Елена Орлова")));

  // Notes (4)
  out.notes.append(makeNote(QStringLiteral("dbg-n1"),
                            pick(lang, "Debug Workspace Overview", "Обзор тестового профиля Debug"),
                            QStringLiteral("debug"),
                            pick(lang,
                                 "# Debug Profile (Light)\n\n"
                                 "Use the top toolbar to switch between **Light** and **Heavy** datasets.\n"
                                 "- Active WIP task: #DBG-2\n"
                                 "- Review branch: #DBG-4\n"
                                 "- Blocked task: #DBG-5\n",
                                 "# Профиль Debug (Мало данных)\n\n"
                                 "Используйте панель сверху, чтобы переключаться между **Мало** и **Много** данных.\n"
                                 "- В работе: #DBG-2\n"
                                 "- На ревью: #DBG-4\n"
                                 "- Заблокировано: #DBG-5\n"),
                            true,
                            now));
  out.notes.append(makeNote(QStringLiteral("dbg-n2"),
                            pick(lang, "Post-Mortem: Token & DB Failures", "Постмортем: ошибки токена и БД"),
                            QStringLiteral("postmortems"),
                            QStringLiteral("# Post-Mortem\n\n"
                                           "## Error 1\n"
                                           "```\n"
                                           "TypeError: Cannot read properties of undefined (reading 'token')\n"
                                           "  at refreshSession (src/auth/client.ts:84)\n"
                                           "```\n"
                                           "**Fix:** guard empty auth payload before reading `.token`.\n\n"
                                           "## Error 2\n"
                                           "```\n"
                                           "ECONNREFUSED 127.0.0.1:5432\n"
                                           "```\n"
                                           "**Fix:** start local Postgres container before integration tests.\n"),
                            false,
                            now.addDays(-1)));
  out.notes.append(makeNote(QStringLiteral("dbg-n3"),
                            pick(lang, "Debug Log — Cache Warmup", "Лог отладки — прогрев кэша"),
                            QStringLiteral("logs"),
                            pick(lang,
                                 "# Debug Log\n\n- `/hyp` cold start allocates twice\n- `/log` 10:15 verified single pass\n",
                                 "# Лог отладки\n\n- `/hyp` холодный старт аллоцирует дважды\n- `/log` 10:15 проверен один проход\n"),
                            false,
                            now.addSecs(-5400)));
  out.notes.append(makeNote(QStringLiteral("dbg-n4"),
                            pick(lang, "Sprint Notes", "Заметки спринта"),
                            QStringLiteral("debug"),
                            pick(lang, "Linked items: #DBG-2 and #DBG-4.\n", "Связанные задачи: #DBG-2 и #DBG-4.\n"),
                            false,
                            now.addDays(-2)));

  // Saved view (1)
  out.savedViews.append(heap::savedviews::SavedView{.id = QStringLiteral("dbg-sv-1"),
                                                    .name = pick(lang, "Blocked & Urgent", "Срочные и блок"),
                                                    .query = QStringLiteral("is:open"),
                                                    .priorities = {QStringLiteral("P0"), QStringLiteral("P1")},
                                                    .sort = QStringLiteral("manual"),
                                                    .archived = false,
                                                    .showDone = false,
                                                    .view = QStringLiteral("board")});

  out.docsState = buildDocsJson(lang, false);
}

void buildHeavy(Payload& out, const QDate& today, Lang lang) {
  const QDateTime now(today, QTime(11, 0));

  // People (20)
  static const char* kColors[] = {"#5aa9e6", "#a855f7", "#6ec18a", "#dcb86b", "#e6624c", "#5cc2dd"};
  static const char* kRoles[] = {"Backend", "Frontend", "DevOps", "QA", "Product", "Design"};
  for(int i = 0; i < 20; ++i) {
    const char* st = (i < 5) ? "pinged" : (i < 10 ? "todo" : "idle");
    out.people.append(makePerson(QStringLiteral("dbg-p%1").arg(i + 1),
                                 pick(lang, "Engineer ", "Инженер ") + QString::number(i + 1),
                                 QString::fromLatin1(kRoles[i % 6]),
                                 pick(lang, "Review PR / confirm contract #", "Ревью PR / контракт #") + QString::number(i + 1),
                                 st,
                                 kColors[i % 6],
                                 now.addDays(-(i % 7))));
  }

  // Tasks (240):
  // - 1..145: Done spread across the last 365 days (heatmap + calibration!)
  // - 146..180: Archived (35)
  // - 181..240: Active (60) including 5 in `prog` (triggers Soft WIP Limit)
  static const char* kPris[] = {"P0", "P1", "P2", "P3"};
  static const char* kTags[] = {"perf", "auth", "ui", "api", "infra", "docs", "bug", "db"};
  static const char* kAreasEn[] = {"Auth", "Cache", "Queue", "Sync", "Search", "Editor", "Billing", "CLI"};
  static const char* kAreasRu[] = {"Авторизация", "Кэш", "Очередь", "Синк", "Поиск", "Редактор", "Биллинг", "CLI"};

  int id = 1;
  // 145 done tasks over 365 days
  for(int i = 0; i < 145; ++i) {
    const int daysAgo = (i * 364) / 145 + (i % 3 == 0 ? 0 : 1);
    const QDate day = today.addDays(-qMin(364, daysAgo));
    const int est = 30 + (i % 6) * 30;
    const int act = qMax(15, est + ((i % 5) - 2) * 15);
    const QString title = QStringLiteral("%1: %2 #%3")
                              .arg(pick(lang, kAreasEn[i % 8], kAreasRu[i % 8]))
                              .arg(pick(lang, "Completed task", "Выполненная задача"))
                              .arg(id);
    Task t = makeTask(id,
                      title,
                      pick(lang, "Synthetic done task for 365-day retrospective.", "Тестовая закрытая задача для ретро."),
                      kPris[i % 4],
                      "done");
    t.estimateMinutes = est;
    t.statusChangedAt = QDateTime(day, QTime(10 + (i % 9), (i * 7) % 60));
    addSession(t, QDateTime(day, QTime(9 + (i % 6), 0)), act);
    addLabel(t, kTags[i % 8]);
    if(i % 4 == 0) {
      t.branch = QStringLiteral("feat/DBG-%1-impl").arg(id);
    }
    out.tasks.append(t);
    ++id;
  }

  // 35 archived tasks
  for(int i = 0; i < 35; ++i) {
    const QDate day = today.addDays(-40 - i * 3);
    Task t = makeTask(id,
                      QStringLiteral("%1: %2 #%3")
                          .arg(pick(lang, kAreasEn[i % 8], kAreasRu[i % 8]))
                          .arg(pick(lang, "Archived item", "Архивная задача"))
                          .arg(id),
                      pick(lang, "Older archived task.", "Старая архивная задача."),
                      kPris[1 + (i % 3)],
                      "done");
    t.archived = true;
    t.estimateMinutes = 45;
    t.statusChangedAt = QDateTime(day, QTime(16, 0));
    addLabel(t, kTags[(i + 2) % 8]);
    out.tasks.append(t);
    ++id;
  }

  // 60 active tasks (5 in prog to trigger Soft WIP warning)
  for(int i = 0; i < 60; ++i) {
    const char* st = (i < 5) ? "prog" : (i < 13) ? "review" : (i < 21) ? "blocked" : (i < 27) ? "half" : (i < 44) ? "todo" : "backlog";
    const QString title = QStringLiteral("%1: %2 #%3")
                              .arg(pick(lang, kAreasEn[i % 8], kAreasRu[i % 8]))
                              .arg(pick(lang, "Active work", "Активная задача"))
                              .arg(id);
    Task t = makeTask(id,
                      title,
                      pick(lang, "Heavy profile task covering priorities, checklists, and links.", "Задача нагрузочного профиля."),
                      kPris[i % 4],
                      st);
    t.estimateMinutes = 30 + (i % 5) * 30;
    t.statusChangedAt = now.addDays(-(i % 14));
    if(i % 3 == 0) {
      t.dueAt = QDateTime(today.addDays((i % 18) - 4), QTime(18, 0));
      t.dueHasTime = (i % 6 == 0);
    }
    if(i < 12) {
      t.scheduledAt = QDateTime(today.addDays(i % 5), QTime(10 + (i % 7), 0));
      t.scheduledHasTime = true;
    }
    if(i < 15) {
      t.branch = QStringLiteral("feat/DBG-%1-work").arg(id);
    }
    if(i % 2 == 0) {
      addCheck(t, pick(lang, "Implement change", "Реализовать изменение"), i % 4 == 0);
      addCheck(t, pick(lang, "Add unit test", "Добавить тест"), false);
    }
    if(i < 5) {
      addSession(t, now.addSecs(-3600LL * (i + 1)), 25 + i * 10);
    }
    addLabel(t, kTags[i % 8]);
    if(i >= 13 && i < 21) {
      const int pIdx = (i - 13) % 8;
      out.waitingOn.append(WaitingOn{
          .taskId = t.id, .personId = QStringLiteral("dbg-p%1").arg(pIdx + 1), .since = now.addDays(-(1 + (i % 5))), .remindedAt = {}});
    }
    out.tasks.append(t);
    ++id;
  }

  // Events (~55 across -14..+14 days)
  for(int d = -14; d <= 14; ++d) {
    const QDate day = today.addDays(d);
    if(day.dayOfWeek() >= 6) {
      continue;
    }
    out.events.append(makeEvent(QStringLiteral("dbg-hev-st-%1").arg(d + 14),
                                pick(lang, "Daily Standup", "Ежедневный стендап"),
                                "standup",
                                day,
                                10.0,
                                10.5,
                                pick(lang, "Team", "Команда")));
    out.events.append(
        makeEvent(QStringLiteral("dbg-hev-fc-%1").arg(d + 14), pick(lang, "Deep Work", "Фокус-блок"), "focus", day, 13.0, 14.5));
    if(d % 2 == 0) {
      out.events.append(makeEvent(QStringLiteral("dbg-hev-sy-%1").arg(d + 14),
                                  pick(lang, "Architecture Sync", "Архитектурный синк"),
                                  "sync",
                                  day,
                                  16.0,
                                  17.0,
                                  pick(lang, "Tech Leads", "Тимлиды")));
    }
    if(d == 0 || d == 3) {
      out.events.append(makeEvent(QStringLiteral("dbg-hev-ov-%1").arg(d + 14),
                                  pick(lang, "1:1 Review", "1:1 ревью"),
                                  "oneone",
                                  day,
                                  16.5,
                                  17.25,
                                  pick(lang, "Engineer 1", "Инженер 1")));
    }
  }

  // Notes (36): 1 huge 500+ line stress-test note + postmortems + logs + normal notes
  out.notes.append(makeNote(QStringLiteral("dbg-hn-stress"),
                            pick(lang, "Architecture Stress-Test (500+ lines)", "Нагрузочная спецификация (500+ строк)"),
                            QStringLiteral("debug"),
                            buildHeavyMarkdown(lang),
                            true,
                            now));
  out.notes.append(makeNote(QStringLiteral("dbg-hn-pm1"),
                            pick(lang, "Post-Mortem: Token & DB Failures", "Постмортем: ошибки токена и БД"),
                            QStringLiteral("postmortems"),
                            QStringLiteral("# Post-Mortem\n\n"
                                           "```\nTypeError: Cannot read properties of undefined (reading 'token')\n```\n"
                                           "Fix: check auth response before parsing.\n\n"
                                           "```\nECONNREFUSED 127.0.0.1:5432\n```\n"
                                           "Fix: ensure Postgres container is running.\n"),
                            false,
                            now.addDays(-3)));
  out.notes.append(makeNote(QStringLiteral("dbg-hn-pm2"),
                            pick(lang, "Post-Mortem: OOM in Worker Queue", "Постмортем: OOM в очереди воркеров"),
                            QStringLiteral("postmortems"),
                            QStringLiteral("# Worker OOM\n\n"
                                           "```\nstd::bad_alloc in BatchProcessor::flush\n"
                                           "SIGABRT (exit code 134)\n```\n"
                                           "Fix: cap queue batch size at 512 items.\n"),
                            false,
                            now.addDays(-12)));
  for(int i = 1; i <= 33; ++i) {
    const QString folder = (i % 3 == 0) ? QStringLiteral("logs") : (i % 3 == 1 ? QStringLiteral("debug") : QStringLiteral("specs"));
    QString body = QStringLiteral("# %1 %2\n\n").arg(pick(lang, "Debug Note", "Тестовая заметка")).arg(i);
    body += pick(lang,
                 "Reference tasks: #DBG-181, #DBG-182. Contains searchable tokens: latency, cache, retry, jwt.\n\n",
                 "Связанные задачи: #DBG-181, #DBG-182. Ключевые слова для поиска: latency, cache, retry, jwt.\n\n");
    if(i % 3 == 0) {
      body += QStringLiteral("- `/hyp` check pool exhaustion\n- `/log` p99 stayed below 12ms\n");
    }
    out.notes.append(makeNote(QStringLiteral("dbg-hn-%1").arg(i),
                              pick(lang, "Debug Note ", "Тестовая заметка ") + QString::number(i),
                              folder,
                              body,
                              i == 1,
                              now.addDays(-i)));
  }

  // Saved views (4)
  out.savedViews.append(heap::savedviews::SavedView{.id = QStringLiteral("dbg-hsv-1"),
                                                    .name = pick(lang, "Urgent P0/P1", "Срочные P0/P1"),
                                                    .query = QStringLiteral("is:open"),
                                                    .priorities = {QStringLiteral("P0"), QStringLiteral("P1")},
                                                    .sort = QStringLiteral("manual"),
                                                    .archived = false,
                                                    .showDone = false,
                                                    .view = QStringLiteral("board")});
  out.savedViews.append(heap::savedviews::SavedView{.id = QStringLiteral("dbg-hsv-2"),
                                                    .name = pick(lang, "In Review", "На ревью"),
                                                    .query = QStringLiteral("status:review"),
                                                    .priorities = {},
                                                    .sort = QStringLiteral("manual"),
                                                    .archived = false,
                                                    .showDone = false,
                                                    .view = QStringLiteral("list")});
  out.savedViews.append(heap::savedviews::SavedView{.id = QStringLiteral("dbg-hsv-3"),
                                                    .name = pick(lang, "Blocked Items", "Заблокированные"),
                                                    .query = QStringLiteral("status:blocked"),
                                                    .priorities = {},
                                                    .sort = QStringLiteral("manual"),
                                                    .archived = false,
                                                    .showDone = false,
                                                    .view = QStringLiteral("list")});
  out.savedViews.append(heap::savedviews::SavedView{.id = QStringLiteral("dbg-hsv-4"),
                                                    .name = pick(lang, "Completed Archive", "Архив готовых"),
                                                    .query = QStringLiteral("status:done"),
                                                    .priorities = {},
                                                    .sort = QStringLiteral("manual"),
                                                    .archived = true,
                                                    .showDone = true,
                                                    .view = QStringLiteral("list")});

  out.docsState = buildDocsJson(lang, true);
}

}  // namespace

namespace DebugSeedData {

Payload build(Scale scale, const QDate& today, Lang lang) {
  Payload out;
  const SampleData::Lang sLang = (lang == Lang::Ru) ? SampleData::Lang::Ru : SampleData::Lang::En;
  out.statuses = SampleData::statuses(sLang);
  if(scale == Scale::Heavy) {
    buildHeavy(out, today, lang);
  } else {
    buildLight(out, today, lang);
  }
  return out;
}

}  // namespace DebugSeedData
