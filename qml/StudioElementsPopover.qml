pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as QQC
import TodoCpp
import "WorkspacePresets.js" as WP

// Categorized catalog popup opened from the "+ Elements" button in the top Studio bar.
QQC.Popup {
    id: root
    objectName: "ws-elements-popover"

    property string activeCategory: "all"
    property string searchQuery: ""
    property int currentCard: 0
    property real dropX: -1
    property real dropY: -1

    signal elementPicked(string elementType, real dropX, real dropY)

    focus: true
    margins: Theme.spSm
    width: Math.min(Theme.px(780), QQC.Overlay.overlay ? QQC.Overlay.overlay.width - Theme.px(32) : Theme.px(780))
    height: Math.min(Theme.px(560), QQC.Overlay.overlay ? QQC.Overlay.overlay.height - Theme.px(80) : Theme.px(560))
    padding: Theme.spLg
    closePolicy: QQC.Popup.CloseOnEscape | QQC.Popup.CloseOnPressOutsideParent

    PopupArrival { popup: root; dialog: false }

    onOpened: {
        root.activeCategory = "all";
        root.currentCard = 0;
        catFlick.contentY = 0;
        root.searchQuery = "";
        searchInput.text = "";
        searchInput.forceActiveFocus();
    }

    background: Rectangle {
        radius: Theme.radiusXl
        color: Theme.panel
        border.width: 1
        border.color: Theme.borderStrong
    }

    onFilteredCatalogChanged: {
        root.currentCard = 0;
        if (catFlick) catFlick.contentY = 0;
    }

    readonly property var filteredCatalog: {
        const q = root.searchQuery.trim().toLowerCase();
        const cat = root.activeCategory;
        const out = [];
        for (let i = 0; i < WP.WIDGET_CATALOG.length; i++) {
            const item = WP.WIDGET_CATALOG[i];
            if (cat !== "all" && item.category !== cat) continue;
            if (q.length > 0) {
                const title = I18n.t(item.titleKey).toLowerCase();
                const desc = I18n.t(item.descKey).toLowerCase();
                const typeMatch = String(item.type).toLowerCase().indexOf(q) >= 0;
                if (title.indexOf(q) < 0 && desc.indexOf(q) < 0 && !typeMatch) continue;
            }
            out.push(item);
        }
        return out;
    }

    function pick(index: int) : void {
        if (!root.opened || index < 0 || index >= root.filteredCatalog.length) return;
        const item = root.filteredCatalog[index];
        const dx = root.dropX, dy = root.dropY;
        root.dropX = -1;
        root.dropY = -1;
        root.close();
        root.elementPicked(String(item.type), dx, dy);
    }

    function focusCard(index: int) : void {
        if (index < 0) { searchInput.forceActiveFocus(Qt.BacktabFocusReason); return; }
        const card = cards.itemAt(index) as WidgetCard;
        if (card) card.takeFocus();
    }

    contentItem: ColumnLayout {
        objectName: "ws-elements-popover-content"
        spacing: Theme.spMd

        // Header & Search
        RowLayout {
            Layout.fillWidth: true
            spacing: Theme.spSm
            Icon { name: "layout"; size: Theme.iconSize; color: Theme.accentStrong }
            Text {
                textFormat: Text.PlainText
                text: I18n.t("ws.elements.title")
                color: Theme.text
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsLg
                font.weight: Theme.fwHeading
            }
            Item { Layout.fillWidth: true }
            DesktopField {
                id: searchInput
                objectName: "ws-elements-search"
                Layout.preferredWidth: Theme.px(220)
                implicitHeight: Theme.px(30)
                placeholderText: I18n.t("ws.elements.searchPh")
                color: Theme.text
                placeholderTextColor: Theme.textDim
                font.family: Theme.fontUi
                font.pixelSize: Theme.fsSm
                background: FieldFrame {}
                onTextChanged: root.searchQuery = text
                Keys.onPressed: (e) => {
                    const enter = e.key === Qt.Key_Enter || e.key === Qt.Key_Return;
                    if (!enter && e.key !== Qt.Key_Down) return;
                    e.accepted = true;
                    if (e.isAutoRepeat || !root.filteredCatalog.length) return;
                    if (enter && root.searchQuery.trim().length) root.pick(0);
                    else root.focusCard(0);
                }
            }
        }

        // Category pills
        Flow {
            Layout.fillWidth: true
            spacing: Theme.spXs
            Repeater {
                model: WP.WIDGET_CATEGORIES
                delegate: PillButton {
                    id: catPill
                    required property var modelData
                    objectName: "ws-cat-" + String(catPill.modelData.id)
                    small: true
                    primary: root.activeCategory === catPill.modelData.id
                    solid: root.activeCategory === catPill.modelData.id && Style.fills
                    text: I18n.t(String(catPill.modelData.titleKey))
                    onClicked: root.activeCategory = String(catPill.modelData.id)
                }
            }
        }

        Rectangle { Layout.fillWidth: true; Layout.preferredHeight: 1; color: Theme.border }

        // 3-column (or 2-column on narrow) scrollable catalog cards with miniature previews
        Flickable {
            id: catFlick
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            contentWidth: width
            contentHeight: catGrid.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            QQC.ScrollBar.vertical: ThinScrollBar {}

            GridLayout {
                id: catGrid
                width: catFlick.width - Theme.spSm
                columns: catGrid.width >= Theme.px(620) ? 3 : 2
                columnSpacing: Theme.spSm
                rowSpacing: Theme.spSm

                Repeater {
                    id: cards
                    model: root.filteredCatalog
                    delegate: WidgetCard {}
                    component WidgetCard: Rectangle {
                        id: card
                        required property int index
                        function takeFocus() { cardCA.forceActiveFocus(Qt.TabFocusReason); }
                        required property var modelData
                        objectName: "ws-add-" + String(card.modelData.type)
                        // Software-rendered vector icons can bleed outside a clipped Flickable.
                        readonly property bool inViewport: y >= catFlick.contentY && y + height <= catFlick.contentY + catFlick.height
                        Layout.preferredWidth: Math.floor((catGrid.width - (catGrid.columns - 1) * catGrid.columnSpacing) / catGrid.columns)
                        Layout.maximumWidth: Layout.preferredWidth
                        implicitHeight: cardCol.implicitHeight + 2 * Theme.spSm
                        radius: Theme.radiusLg
                        color: cardCA.hovered ? Theme.surfaceCardHover : Theme.surfaceCard
                        border.width: cardCA.hovered ? 2 : 1
                        border.color: cardCA.hovered ? Theme.accent : Theme.border

                        ColumnLayout {
                            id: cardCol
                            anchors.fill: parent
                            anchors.margins: Theme.spSm
                            spacing: Theme.spSm

                            StudioElementPreview {
                                Layout.fillWidth: true
                                widgetType: String(card.modelData.type)
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: Theme.spXs
                                Icon {
                                    opacity: card.inViewport ? 1 : 0
                                    name: String(card.modelData.icon || "columns")
                                    size: Theme.iconSize
                                    color: Theme.accentStrong
                                }
                                Text {
                                    Layout.fillWidth: true
                                    textFormat: Text.PlainText
                                    text: I18n.t(String(card.modelData.titleKey))
                                    color: Theme.text
                                    font.family: Theme.fontUi
                                    font.pixelSize: Theme.fsMd
                                    font.weight: Theme.fwTitle
                                    elide: Text.ElideRight
                                }
                                Rectangle {
                                    radius: Theme.radiusXs
                                    color: Theme.accentSoft
                                    implicitWidth: addPlus.implicitWidth + 8
                                    implicitHeight: Theme.px(18)
                                    Text {
                                        id: addPlus
                                        anchors.centerIn: parent
                                        textFormat: Text.PlainText
                                        text: "+"
                                        color: Theme.accentStrong
                                        font.family: Theme.fontUi
                                        font.pixelSize: Theme.fsXs
                                        font.weight: Theme.fwHeading
                                    }
                                }
                            }

                            Text {
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                wrapMode: Text.WordWrap
                                maximumLineCount: 2
                                elide: Text.ElideRight
                                text: I18n.t(String(card.modelData.descKey))
                                color: Theme.textDim
                                font.family: Theme.fontUi
                                font.pixelSize: Theme.fsXs
                            }
                        }

                        ClickArea {
                            id: cardCA
                            // One Tab stop for the grid, arrows move that stop.
                            activeFocusOnTab: activeFocus || card.index === root.currentCard
                            label: I18n.t(String(card.modelData.titleKey))
                            onActivated: root.pick(card.index)
                            onActiveFocusChanged: {
                                if (!activeFocus) return;
                                root.currentCard = card.index;
                                if (card.y < catFlick.contentY) catFlick.contentY = card.y;
                                else if (card.y + card.height > catFlick.contentY + catFlick.height)
                                    catFlick.contentY = card.y + card.height - catFlick.height;
                            }
                            Keys.onLeftPressed: root.focusCard(Math.max(0, card.index - 1))
                            Keys.onRightPressed: root.focusCard(card.index + 1)
                            Keys.onUpPressed: root.focusCard(card.index - catGrid.columns)
                            Keys.onDownPressed: root.focusCard(card.index + catGrid.columns)
                        }
                    }
                }
            }
        }
    }
}
