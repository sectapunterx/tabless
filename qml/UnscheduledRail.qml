pragma ComponentBehavior: Bound
import QtQuick
import TodoCpp

// Use the grid's filtered days in display order. A due time is a deadline,
// not a reservation. Only a timed plan or the task's own focus slot claims
// time. A meeting that merely references the task does not.
UndatedTray {
    id: root
    includeUndated: false
    property var days: []
    property var reservations: []

    deadlineItems: {
        const slotted = new Set();
        for (const e of root.reservations) {
            if (e.taskSlot && e.taskId && e.profileId === AppController.activeProfileId)
                slotted.add(e.taskId);
        }
        const due = [];
        for (const day of root.days) {
            for (const t of day.tasks) {
                if (t.ghost || t.scheduled || !t.deadline || t.archived || t.scheduledHasTime
                        || slotted.has(t.id) || AppController.statusCategory(t.status) === "done") continue;
                due.push(t);
            }
        }
        return due;
    }
}
