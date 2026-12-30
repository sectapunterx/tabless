pragma ComponentBehavior: Bound
import QtQuick
import TodoCpp

// The destination picker must show the board a task will actually land
// on, without switching the application or its undo history while typing.
QtObject {
    id: picker
    required property string profileId
    required property bool watching
    readonly property string owner: profileId || AppController.activeProfileId
    readonly property var columns: _workflow.statuses || []
    readonly property var ids: columns.map(s => s.id)
    readonly property var names: columns.map(s => s.name)
    readonly property string selected: _pickedOwner === owner && ids.includes(_pickedId)
                                       ? _pickedId : String(_workflow.defaultStatus || "")
    property string _pickedOwner: ""
    property string _pickedId: ""
    property var _workflow: ({})

    function refresh() : void {
        const next = AppController.profileById(picker.owner, true);
        if (next.id !== picker._workflow.id || next.defaultStatus !== picker._workflow.defaultStatus
            || JSON.stringify(next.statuses) !== JSON.stringify(picker._workflow.statuses))
            picker._workflow = next;
    }
    function choose(id: string) : void {
        picker._pickedOwner = picker.owner;
        picker._pickedId = id;
    }
    function reset(id: string) : void {
        picker.refresh();
        picker.choose(id);
    }
    function nameOf(id: string) : string {
        const i = picker.ids.indexOf(id);
        return i >= 0 ? picker.names[i] : id;
    }

    onOwnerChanged: picker.refresh()
    onWatchingChanged: if (picker.watching) picker.refresh()
    Component.onCompleted: picker.refresh()
    readonly property Connections changes: Connections {
        target: AppController
        enabled: picker.watching
        function onStatusesChanged() { picker.refresh(); }
        function onProfilesChanged() { picker.refresh(); }
    }
}
