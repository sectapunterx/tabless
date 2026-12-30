// The Jira sprint marker (APP-255): a fact from the last pull, drawn where a
// day is. Hidden without a sprint; names it and says when it ends.
import QtQuick
import QtTest
import TodoCpp

TestCase {
    id: tc
    name: "SprintMarker"
    when: windowShown
    visible: true
    width: 400
    height: 200

    Item { id: host; anchors.fill: parent }

    function make(props) {
        const o = createTemporaryQmlObject("import TodoCpp; SprintMarker {}", host);
        verify(o !== null);
        for (const k in props) o[k] = props[k];
        return o;
    }

    function test_hidden_without_a_sprint() {
        const m = make({});
        verify(!m.visible);
        compare(m.tipText, "");
        m.sprint = null;
        verify(!m.visible);
        compare(m.source, "");
        verify(!findChild(m, "sprint-marker-open").enabled);
    }

    function test_two_sources_have_different_labels_and_open_from_the_keyboard() {
        const sprint = { key: "team/14", name: "Iteration ".repeat(20), sprintId: 14, disambiguate: true,
                         site: "https://jira.example.test", end: new Date(2026, 9, 16), tasks: 2 };
        const m = make({ sprint: sprint, width: 140 });
        const label = findChild(m, "sprint-marker-label");
        verify(label.text.startsWith("jira.example.test · #14"));
        compare(label.visible, true);
        verify(m.tipText.includes(sprint.name));
        const hit = findChild(m, "sprint-marker-open");
        const seen = [];
        m.openRequested.connect(item => seen.push(item.sprint.key));
        hit.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Return);
        compare(seen.length, 1);
        compare(seen[0], sprint.key);
        m.sprint = Object.assign({}, sprint, {key:"other/14", site:"https://other.example.test"});
        verify(label.text.startsWith("other.example.test · #14"));
        m.compact = true;
        keyClick(Qt.Key_Return);
        compare(seen[1], "other/14");
        m.sprint = null;
        hit.activated();
        compare(seen.length, 2);
    }

    function test_names_the_sprint_and_its_end() {
        const m = make({ sprint: { name: "S 14", state: "active", end: "2026-10-16", tasks: 2 } });
        verify(m.visible);
        verify(m.implicitWidth > 0);
        verify(m.tipText.indexOf("S 14") >= 0, m.tipText);
    }

    function test_rule_and_compact() {
        const m = make({ sprint: { name: "S 14", end: "2026-10-16" }, rule: true });
        m.height = 120;
        verify(m.visible);
        const c = make({ sprint: { name: "S 14", end: "2026-10-16" }, compact: true });
        compare(c.implicitWidth, c.implicitHeight);
    }
}
