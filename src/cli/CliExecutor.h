#pragma once

#include "cli/CliCore.h"

#include <QDateTime>

#include <functional>

class AppController;

namespace heap::cli {

// A terminal lookup dispatched to the GUI shares its background worker.
void executeSeen(AppController& controller, const Request& request, std::function<void(Response)> reply);

// Spool verification and copying happen on a worker. Completion is delivered
// only after saveTerminalLog has durably saved the note in its original profile.
void executeTerminalCapture(AppController& controller, const Request& request, const QDateTime& now, std::function<void(Response)> reply);

// Complete on the GUI thread after the asynchronous sync and any local save.
void executeSync(AppController& controller, const Request& request, std::function<void(Response)> reply);

// Answers a verb against a live AppController: the window's own (a request
// over the single-instance socket) or a headless one a `heap` run built on the
// same data directory. Mutations go through the controller's own entry points
// — quickTaskDraft + saveTask for add, moveTask for done — so ids, ranks,
// statusChangedAt, recurrence, undo and the save are exactly what the UI gets.
// A verb aimed at another profile switches to it for the change and back
// (which, like any profile switch, ends the window's undo history).
//
// `open` emits openTaskRequested; the window brings itself forward on it.
// Does not flush the save; a headless caller does that before exiting.
Response execute(AppController& controller, const Request& request, const QDateTime& now);

// `add`/`done` with no window open: a headless AppController on the data dir
// (the caller holds it and has called AppController::setHeadless), the verb,
// the save flushed. A state.json that cannot be read or is damaged is refused
// before the controller exists and left as it is: the window recovers it and
// says so, a script running `heap add` would not (CLI-1).
Response applyHeadless(const Request& request, const QDateTime& now);

}  // namespace heap::cli
