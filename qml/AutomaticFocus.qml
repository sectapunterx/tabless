pragma ComponentBehavior: Bound
import QtQuick
import TodoCpp

// Shared by Quick Capture and the form. Replacing the title, on its own,
// should never rescan the calendar or reset the user's choice.
AppSwitch {
    id: root
    required property bool eligible
    required property string statusId
    required property int minutes
    property bool skipped: false
    property int _revision: 0

    readonly property var offer: root.eligible && root.statusId && root._revision >= 0
                                 ? AppController.automaticFocusOffer(root.statusId, root.minutes) : ({})
    visible: !!root.offer.start
    checked: !root.skipped
    onToggled: root.skipped = !root.checked
    text: !root.offer.start ? "" : I18n.t("capture.reserveSlot")
          .arg(I18n.fmtDate(root.offer.start)).arg(I18n.fmtTime(root.offer.start)).arg(I18n.fmtTime(root.offer.end))
    font.pixelSize: Theme.fsSm
    leftPadding: 0
    spacing: Theme.spSm
    HoverHandler { cursorShape: root.enabled ? Qt.PointingHandCursor : Qt.ForbiddenCursor }
    function attach(draft) {
        draft._focusOffer = root.checked && root.visible && !draft.someday
                && !(draft.scheduledAt && isFinite(draft.scheduledAt.getTime())) ? root.offer : {};
    }
    function changed(draft) {
        const before = draft._focusOffer;
        if (!before || !before.start) return false;
        ++root._revision;
        return !root.offer.start || before.start.getTime() !== root.offer.start.getTime() || before.minutes !== root.offer.minutes;
    }
}
